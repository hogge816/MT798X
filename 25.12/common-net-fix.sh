#!/bin/bash
# Shared 25.12 network fixes for MT7981 and S20P (MT7986).
# Run from the OpenWrt source root AFTER diy-part1.sh / s20p-packages.sh / Align Go
# and BEFORE make defconfig.
set -euo pipefail

echo "=========================================="
echo "执行 25.12 通用网络修复 (UPnP / Nikki / IPv6 PD)"
echo "=========================================="

# ---------------------------------------------------------
# 1. 解除 VIKINGYFY/packages 与 feeds 重名冲突（仅 diy-part1.sh 布局）
# ---------------------------------------------------------
VIKING_DIR="package/custom/luci-app-homeproxy"
if [ -f "$VIKING_DIR/miniupnpd/Makefile" ]; then
  for pkg in miniupnpd luci-app-upnp sing-box luci-app-homeproxy; do
    if [ ! -f "$VIKING_DIR/$pkg/Makefile" ]; then
      echo "❌ $VIKING_DIR/$pkg/Makefile 不存在，中止去重以避免包缺失" >&2
      exit 1
    fi
  done

  python3 - <<'PY'
import pathlib, shutil

targets = {"miniupnpd", "luci-app-upnp", "sing-box", "luci-app-homeproxy"}
# scripts/feeds 会创建 feeds/base -> ../package 的符号链接（隐式 base feed），
# 必须跳过符号链接与指向 package/ 内的目录，否则会误删 VIKINGYFY 自身包目录。
package_root = pathlib.Path("package").resolve()
feeds_dir = pathlib.Path("feeds")
if feeds_dir.is_dir():
    for feed in feeds_dir.iterdir():
        if feed.is_symlink() or not feed.is_dir():
            continue
        resolved_feed = feed.resolve()
        if resolved_feed == package_root or package_root in resolved_feed.parents:
            continue
        for name in targets:
            for path in feed.rglob(name):
                if path.is_symlink():
                    path.unlink()
                elif path.is_dir() and (path / "Makefile").is_file():
                    real = path.resolve()
                    if real == package_root or package_root in real.parents:
                        continue
                    print(f">>> 移除冲突 feed 包目录: {path}")
                    shutil.rmtree(path)

for feed_dir in pathlib.Path("package/feeds").glob("*"):
    if not feed_dir.is_dir():
        continue
    for name in targets:
        link = feed_dir / name
        if link.is_symlink() or link.exists():
            print(f">>> 移除冲突 package/feeds 链接: {link}")
            if link.is_symlink() or link.is_file():
                link.unlink()
            else:
                shutil.rmtree(link)
PY
  rm -rf tmp/.packageinfo tmp/.config-package.in tmp/info
  for pkg in miniupnpd luci-app-upnp sing-box luci-app-homeproxy; do
    if [ ! -f "$VIKING_DIR/$pkg/Makefile" ]; then
      echo "❌ 去重后 $VIKING_DIR/$pkg/Makefile 丢失" >&2
      exit 1
    fi
  done
  echo "✅ 已去重 miniupnpd / luci-app-upnp / sing-box / luci-app-homeproxy（采用 VIKINGYFY/packages 版本）"
fi

# ---------------------------------------------------------
# 2. 修复 miniupnpd STUN 探测触发 "Port forwarding is now disabled"
# ---------------------------------------------------------
UPNP_INIT=""
if [ -f "$VIKING_DIR/miniupnpd/files/miniupnpd.init" ]; then
  UPNP_INIT="$VIKING_DIR/miniupnpd/files/miniupnpd.init"
elif [ -f "feeds/packages/net/miniupnpd/files/miniupnpd.init" ]; then
  UPNP_INIT="feeds/packages/net/miniupnpd/files/miniupnpd.init"
else
  echo "❌ 未找到 miniupnpd.init（VIKINGYFY 与 feeds/packages 均缺失）" >&2
  exit 1
fi

python3 - "$UPNP_INIT" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
if "ext_perform_stun=allow-filtered" in text:
    print(f">>> miniupnpd.init 已包含 allow-filtered 修复: {path}")
    raise SystemExit(0)

old = "\tupnpd_write_bool use_stun 0 ext_perform_stun\n"
new = (
    "\tlocal _use_stun _allow_priv\n"
    "\tconfig_get_bool _use_stun config use_stun 0\n"
    "\tconfig_get_bool _allow_priv config ext_allow_private_ipv4 1\n"
    "\tif [ \"$_use_stun\" = 1 ]; then\n"
    "\t\tif [ \"$_allow_priv\" = 1 ]; then\n"
    "\t\t\techo \"ext_perform_stun=allow-filtered\"\n"
    "\t\telse\n"
    "\t\t\techo \"ext_perform_stun=yes\"\n"
    "\t\tfi\n"
    "\telse\n"
    "\t\techo \"ext_perform_stun=no\"\n"
    "\tfi\n"
)
if old not in text:
    raise SystemExit(f"Expected STUN line not found in {path}")
path.write_text(text.replace(old, new, 1), encoding="utf-8")
PY
sh -n "$UPNP_INIT"
echo "✅ miniupnpd.init 已启用 ext_perform_stun=allow-filtered ($UPNP_INIT)"

# ---------------------------------------------------------
# 3. 修复 Nikki 默认配置对 FullCone NAT1 与 UPnP STUN 的干扰
# ---------------------------------------------------------
patched_nikki=0
for NIKKI_CONF in "package/custom/nikki/nikki/files/nikki.conf" "package/custom/nikki/files/nikki.conf"; do
  [ -f "$NIKKI_CONF" ] || continue
  python3 - "$NIKKI_CONF" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

old_bypass = "\toption 'bypass_china_mainland_ip' '0'\n"
new_bypass = "\toption 'bypass_china_mainland_ip' '1'\n"
if old_bypass in text:
    text = text.replace(old_bypass, new_bypass, 1)

if "services/miniupnpd" not in text:
    anchor = "\tlist 'cgroup' 'services/dnsmasq'\n"
    if anchor in text:
        text = text.replace(anchor, anchor + "\tlist 'cgroup' 'services/miniupnpd'\n", 1)
    else:
        raise SystemExit(f"Expected dnsmasq cgroup anchor not found in {path}")

path.write_text(text, encoding="utf-8")
PY
  patched_nikki=1
  echo "✅ Nikki 默认配置已优化 ($NIKKI_CONF)"
done
if [ "$patched_nikki" = 0 ]; then
  echo "⚠️ 未找到 nikki.conf，跳过 Nikki 默认配置优化"
fi

# ---------------------------------------------------------
# 4. 首启网络默认配置（LAN IPv6 DHCP+RA + 上游 PD ip6assign=56 + UPnP + FullCone）
# ---------------------------------------------------------
mkdir -p files/etc/uci-defaults files/usr/bin

cat > files/etc/uci-defaults/98-common-net-ipv6-upnp << 'UCIDEF'
#!/bin/sh

# 1. LAN IPv6: DHCP+RA 模式 + 上游 PD (ip6assign=56)
if uci -q get network.wan6 >/dev/null; then
	[ -n "$(uci -q get network.wan6.reqprefix)" ] || uci -q set network.wan6.reqprefix='auto'
fi
if uci -q get network.lan >/dev/null; then
	uci -q set network.lan.ip6assign='56'
	[ -n "$(uci -q get network.lan.ip6hint)" ] || uci -q set network.lan.ip6hint='0'
	uci -q commit network
fi

if uci -q get dhcp.lan >/dev/null; then
	uci -q set dhcp.lan.ra='server'
	uci -q set dhcp.lan.dhcpv6='server'
	uci -q set dhcp.lan.ra_slaac='1'
	uci -q delete dhcp.lan.ra_flags 2>/dev/null || true
	uci -q add_list dhcp.lan.ra_flags='managed-config'
	uci -q add_list dhcp.lan.ra_flags='other-config'
	uci -q set dhcp.lan.ra_useleasetime='1'
	uci -q commit dhcp
fi

# 2. UPnP: 允许 CGNAT/私网 WAN IP，关闭 IPv6 pinhole 防止上游 PD 刷新触发异常
if uci -q get upnpd.config >/dev/null; then
	uci -q set upnpd.config.ext_allow_private_ipv4='1'
	uci -q set upnpd.config.ipv6_disable='1'
	uci -q commit upnpd
fi

# 3. Firewall4 FullCone 默认启用，且关闭冲突的 fw4 flow_offloading
if uci -q get firewall.@defaults[0] >/dev/null; then
	[ -n "$(uci -q get firewall.@defaults[0].fullcone)" ] || uci -q set firewall.@defaults[0].fullcone='1'
	uci -q set firewall.@defaults[0].flow_offloading='0'
	uci -q set firewall.@defaults[0].flow_offloading_hw='0'
	uci -q commit firewall
fi

exit 0
UCIDEF
chmod 0755 files/etc/uci-defaults/98-common-net-ipv6-upnp
sh -n files/etc/uci-defaults/98-common-net-ipv6-upnp
echo "✅ 首启网络配置已写入 (files/etc/uci-defaults/98-common-net-ipv6-upnp)"

# ---------------------------------------------------------
# 4.5 默认连接数兜底（未经过 diy-part2.sh 的构建如普通 S20P 默认设为 65536；
#     mt7981-optimize.sh 随后会将其覆写为 32768）
# ---------------------------------------------------------
mkdir -p files/etc/sysctl.d
if [ ! -f files/etc/sysctl.d/99-proxy-optimize.conf ]; then
  cat > files/etc/sysctl.d/99-proxy-optimize.conf << 'SYSCTL'
net.netfilter.nf_conntrack_max=65536
SYSCTL
  echo "✅ 默认连接数已写入 (nf_conntrack_max=65536)"
fi

# ---------------------------------------------------------
# 5. 一键诊断脚本 /usr/bin/check-nat-upnp
# ---------------------------------------------------------
cat > files/usr/bin/check-nat-upnp << 'DIAG'
#!/bin/sh

echo "================ 1. RAM & ZRAM ================"
free -m
[ -x /etc/init.d/zram ] && /etc/init.d/zram status 2>/dev/null | head -n 20 || true
echo "swappiness=$(cat /proc/sys/vm/swappiness 2>/dev/null) min_free_kbytes=$(cat /proc/sys/vm/min_free_kbytes 2>/dev/null) conntrack=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null)/$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null)"

echo ""
echo "================ 2. UPnP (miniupnpd) ================"
echo "UCI enabled=$(uci -q get upnpd.config.enabled) allow_private=$(uci -q get upnpd.config.ext_allow_private_ipv4) use_stun=$(uci -q get upnpd.config.use_stun) ipv6_disable=$(uci -q get upnpd.config.ipv6_disable)"
if pidof miniupnpd >/dev/null 2>&1; then
	echo "miniupnpd: RUNNING (pid: $(pidof miniupnpd))"
else
	echo "miniupnpd: STOPPED"
fi
[ -f /var/etc/miniupnpd.conf ] && grep -E '^(ext_ifname|listening_ip|ext_allow_private_ipv4|ext_perform_stun|ipv6_disable|port)=' /var/etc/miniupnpd.conf || true
nft list chain inet fw4 upnp_prerouting 2>/dev/null | head -n 15 || true

echo ""
echo "================ 3. FullCone NAT & HNAT ================"
echo "UCI firewall: fullcone=$(uci -q get firewall.@defaults[0].fullcone) flow_offloading=$(uci -q get firewall.@defaults[0].flow_offloading) flow_offloading_hw=$(uci -q get firewall.@defaults[0].flow_offloading_hw)"
if [ -r /sys/module/nft_fullcone/refcnt ]; then
	echo "nft_fullcone: LOADED (refcnt=$(cat /sys/module/nft_fullcone/refcnt))"
else
	echo "nft_fullcone: NOT LOADED (SONiC FullCone uses nft_masq)"
fi
srcnat_out="$(nft list chain inet fw4 srcnat_wan 2>/dev/null || true)"
dstnat_out="$(nft list chain inet fw4 dstnat_wan 2>/dev/null || true)"
if printf '%s\n%s\n' "$srcnat_out" "$dstnat_out" | grep -q 'fullcone' && printf '%s\n%s\n' "$srcnat_out" "$dstnat_out" | grep -Eq 'tcp.*udp|udp.*tcp'; then
	echo "SONiC FullCone (TCP+UDP): ACTIVE in fw4"
elif printf '%s\n%s\n' "$srcnat_out" "$dstnat_out" | grep -q 'fullcone'; then
	echo "FullCone: ACTIVE in fw4 (UDP only or partial)"
else
	echo "FullCone: NOT ACTIVE in fw4"
fi
[ -n "$dstnat_out" ] && printf '%s\n' "$dstnat_out"
[ -n "$srcnat_out" ] && printf '%s\n' "$srcnat_out"
if [ -r /sys/kernel/debug/hnat/hook_toggle ]; then
	echo "MTK HNAT hook_toggle: $(cat /sys/kernel/debug/hnat/hook_toggle 2>/dev/null)"
fi

echo ""
echo "================ 4. IPv6 LAN & WAN6 PD ================"
echo "network.lan.ip6assign=$(uci -q get network.lan.ip6assign) network.wan6.reqprefix=$(uci -q get network.wan6.reqprefix)"
uci show dhcp.lan 2>/dev/null | grep -E '\.(ra|dhcpv6|ra_slaac|ra_flags|ra_useleasetime)=' || true
ip -6 addr show dev br-lan scope global 2>/dev/null || true

echo ""
echo "================ 5. WAN IP & 代理劫持检查 ================"
. /lib/functions/network.sh
wan_if=""
wan_ip=""
network_find_wan wan_if && network_get_ipaddr wan_ip "$wan_if"
echo "WAN interface=${wan_if:-none} IPv4=${wan_ip:-none}"
case "$wan_ip" in
	10.*|172.1[6-9].*|172.2[0-9].*|172.3[0-1].*|192.168.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[0-1][0-9].*|100.12[0-7].*)
		echo "⚠️ WAN IP 为私网或 CGNAT 地址：外部 STUN NAT 类型受上级光猫/运营商限制（若光猫非桥接或运营商非 NAT1，终端仍会测出 NAT3）。"
		;;
esac
if pidof mihomo >/dev/null 2>&1; then
	echo "⚠️ Nikki (mihomo) 正在运行：udp_mode=$(uci -q get nikki.proxy.udp_mode) bypass_cn=$(uci -q get nikki.proxy.bypass_china_mainland_ip)（被代理或 Fake-IP 接管的流量不走路由器 FullCone）"
fi
if pidof sing-box >/dev/null 2>&1; then
	echo "⚠️ HomeProxy (sing-box) 正在运行：TUN 接管的流量不走路由器 FullCone，测试 NAT1 时请先关闭代理或绕过 STUN 目标"
fi
DIAG
chmod 0755 files/usr/bin/check-nat-upnp
sh -n files/usr/bin/check-nat-upnp
echo "✅ 诊断工具已写入 (files/usr/bin/check-nat-upnp)"
