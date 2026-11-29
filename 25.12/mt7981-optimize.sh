#!/bin/bash
# MT7981 (256MB RAM) 25.12 dedicated optimization & fix script.
# Run from the OpenWrt source root AFTER diy-part1.sh / diy-part2.sh / diy-partX.sh
# and BEFORE make defconfig.
# Kept separate from shared 25.12/diy-part{1,2}.sh so MT7986/S20P/X60 builds are unaffected.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

echo "=========================================="
echo "执行 MT7981 (256MB RAM) 专项修复与优化脚本"
echo "=========================================="

# ---------------------------------------------------------
# 1. 解除 VIKINGYFY/packages 与 feeds 重名冲突
#    启用修复版 miniupnpd (20261126+) / luci-app-upnp / sing-box / luci-app-homeproxy
# ---------------------------------------------------------
VIKING_DIR="package/custom/luci-app-homeproxy"
if [ ! -d "$VIKING_DIR" ]; then
  echo "❌ 未找到 $VIKING_DIR，请先执行 25.12/diy-part1.sh" >&2
  exit 1
fi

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
# 其中包含 package/custom/luci-app-homeproxy 本身，必须跳过，否则会误删 VIKINGYFY 版本。
package_root = pathlib.Path("package").resolve()
for feed in pathlib.Path("feeds").iterdir():
    if feed.is_symlink() or not feed.is_dir():
        continue
    if feed.resolve() == package_root or package_root in feed.resolve().parents:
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

# ---------------------------------------------------------
# 2. 修复 miniupnpd STUN 探测触发 "Port forwarding is now disabled"
#    当 use_stun=1 且 ext_allow_private_ipv4=1 时写入 ext_perform_stun=allow-filtered
# ---------------------------------------------------------
UPNP_INIT="$VIKING_DIR/miniupnpd/files/miniupnpd.init"
python3 - "$UPNP_INIT" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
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
echo "✅ miniupnpd.init 已启用 ext_perform_stun=allow-filtered 保护并通过语法检查"

# ---------------------------------------------------------
# 3. 合入 ImmortalWrt 主线 fullconenat-nft 修复补丁
#    011-honour-port-range-and-flags.patch（修复 Netlink 属性编号错位与端口范围溢出）
# ---------------------------------------------------------
FC_PATCH_SRC="$SCRIPT_DIR/patches/fullconenat-nft/011-honour-port-range-and-flags.patch"
FC_PATCH_DST="package/network/utils/fullconenat-nft/patches/011-honour-port-range-and-flags.patch"
if [ ! -f "$FC_PATCH_SRC" ]; then
  echo "❌ 缺少补丁文件: $FC_PATCH_SRC" >&2
  exit 1
fi
mkdir -p "$(dirname "$FC_PATCH_DST")"
cp -f "$FC_PATCH_SRC" "$FC_PATCH_DST"
echo "✅ 已合入 fullconenat-nft 补丁: 011-honour-port-range-and-flags.patch"

# ---------------------------------------------------------
# 4. 清理 25.12/diy-part2.sh 面向 daed 追加的内核选项（MT7981 未启用 daed）
#    移除 NF_CONNTRACK_TIMESTAMP/LABELS 可显著减小每条 nf_conn slab 内存占用
# ---------------------------------------------------------
for conf in target/linux/mediatek/filogic/config-*; do
  [ -f "$conf" ] || continue
  sed -i \
    -e '/^CONFIG_CGROUP_BPF=y$/d' \
    -e '/^CONFIG_BPF_JIT_ALWAYS_ON=y$/d' \
    -e '/^CONFIG_NET_ACT_BPF=m$/d' \
    -e '/^CONFIG_NET_CLS_BPF=m$/d' \
    -e '/^CONFIG_XDP_SOCKETS=y$/d' \
    -e '/^CONFIG_BPF_STREAM_PARSER=y$/d' \
    -e '/^CONFIG_NF_CONNTRACK_TIMESTAMP=y$/d' \
    -e '/^CONFIG_NF_CONNTRACK_LABELS=y$/d' \
    "$conf"
done
echo "✅ 已清理 MT7981 无需的 daed/eBPF/conntrack-extra 内核选项"

# ---------------------------------------------------------
# 5. 修复 Nikki 默认配置对 FullCone NAT1 与 UPnP STUN 的干扰
#    - bypass_china_mainland_ip=1：避免国内 STUN/P2P/联机 UDP 掉进 TUN 绕过 nft_fullcone 退化为 NAT3
#    - 绕过 services/miniupnpd cgroup：避免路由器本机 UPnP STUN 探测被代理劫持导致端口转发自禁用
# ---------------------------------------------------------
NIKKI_CONF="package/custom/nikki/nikki/files/nikki.conf"
if [ -f "$NIKKI_CONF" ]; then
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

path.write_text(text, encoding="utf-8")
PY
  echo "✅ Nikki 默认配置已优化（绕过国内 IP 保护 FullCone UDP，绕过 miniupnpd cgroup 保护 STUN）"
else
  echo "⚠️ 未找到 $NIKKI_CONF，跳过 Nikki 默认配置优化"
fi

# ---------------------------------------------------------
# 6. 为 256MB RAM 注入 Go 服务内存软上限（GOGC / GOMEMLIMIT）
#    防止 Go 堆懒回收触发 OOM Killer 误杀 miniupnpd / dnsmasq / uhttpd
# ---------------------------------------------------------
HP_INIT="$VIKING_DIR/luci-app-homeproxy/root/etc/init.d/homeproxy"
if [ -f "$HP_INIT" ]; then
  python3 - "$HP_INIT" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '\t\tuname -r | grep -Eq "^6\\.6" && procd_set_param env "QUIC_GO_DISABLE_GSO"="true"\n'
new = (
    '\t\tif uname -r | grep -Eq "^6\\.6"; then\n'
    '\t\t\tprocd_set_param env "QUIC_GO_DISABLE_GSO=true" "GOGC=40" "GOMEMLIMIT=72MiB"\n'
    '\t\telse\n'
    '\t\t\tprocd_set_param env "GOGC=40" "GOMEMLIMIT=72MiB"\n'
    '\t\tfi\n'
)
if old not in text:
    raise SystemExit(f"Expected procd env line not found in {path}")
path.write_text(text.replace(old, new, 1), encoding="utf-8")
PY
  sh -n "$HP_INIT"
  echo "✅ HomeProxy (sing-box) 已注入 256MB 内存限制 (GOGC=40, GOMEMLIMIT=72MiB)"
fi

DDNS_GO_INIT="feeds/packages/net/ddns-go/files/ddns-go.init"
if [ -f "$DDNS_GO_INIT" ]; then
  python3 - "$DDNS_GO_INIT" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
if "GOMEMLIMIT=" not in text:
    anchor = "\tprocd_set_param respawn\n"
    if anchor not in text:
        raise SystemExit(f"Expected respawn line not found in {path}")
    text = text.replace(
        anchor,
        '\tprocd_set_param env "GOGC=40" "GOMEMLIMIT=24MiB"\n' + anchor,
        1,
    )
    path.write_text(text, encoding="utf-8")
PY
  sh -n "$DDNS_GO_INIT"
  echo "✅ ddns-go 已注入 256MB 内存限制 (GOGC=40, GOMEMLIMIT=24MiB)"
fi

# ---------------------------------------------------------
# 7. 覆写 256MB RAM 专用 sysctl（ZRAM / VM / Conntrack / 缓冲区）
#    覆盖 25.12/diy-part2.sh 的通用 99-proxy-optimize.conf
# ---------------------------------------------------------
mkdir -p files/etc/sysctl.d files/etc/uci-defaults files/usr/bin

cat > files/etc/sysctl.d/99-proxy-optimize.conf << 'SYSCTL'
# ---------------------------------------------------------
# 256MB RAM + ZRAM 虚拟内存优化（MT7981B WR30U / JCG Q30 Pro）
# ---------------------------------------------------------
vm.swappiness=100
vm.page-cluster=0
vm.vfs_cache_pressure=150
vm.min_free_kbytes=12288
vm.watermark_scale_factor=200

# ---------------------------------------------------------
# Conntrack（兼顾 256MB slab 占用与 FullCone UDP 映射稳定性）
# ---------------------------------------------------------
net.netfilter.nf_conntrack_max=16384
net.netfilter.nf_conntrack_tcp_timeout_established=1800
net.netfilter.nf_conntrack_udp_timeout=60
net.netfilter.nf_conntrack_udp_timeout_stream=180

# ---------------------------------------------------------
# TCP 优化
# ---------------------------------------------------------
net.core.netdev_max_backlog=1024
net.core.somaxconn=1024
net.ipv4.tcp_max_syn_backlog=1024
net.ipv4.tcp_fastopen=3
net.ipv4.tcp_slow_start_after_idle=0
net.ipv4.tcp_tw_reuse=1
net.ipv4.tcp_fin_timeout=30
net.ipv4.tcp_keepalive_time=600
net.ipv4.tcp_keepalive_intvl=15
net.ipv4.tcp_keepalive_probes=5
net.ipv4.tcp_max_tw_buckets=4096

# ---------------------------------------------------------
# Socket 缓冲区上限（256MB 安全边界，防止 P2P/QUIC 突发 OOM）
# ---------------------------------------------------------
net.core.rmem_max=2097152
net.core.wmem_max=2097152
net.ipv4.tcp_rmem=4096 87380 2097152
net.ipv4.tcp_wmem=4096 65536 2097152
net.ipv4.tcp_mem=4096 8192 12288
net.ipv4.udp_mem=2048 4096 6144

# ---------------------------------------------------------
# 本地端口范围
# ---------------------------------------------------------
net.ipv4.ip_local_port_range=1024 65535
SYSCTL

# ---------------------------------------------------------
# 8. 首启自动优化脚本（幂等，不覆盖用户后续修改）
# ---------------------------------------------------------
cat > files/etc/uci-defaults/99-mt7981-256m-tune << 'UCIDEF'
#!/bin/sh

# 1. ZRAM 256MB 专项参数（128MB LZ4，高响应防 OOM）
if [ -z "$(uci -q get system.@system[0].zram_size_mb)" ]; then
	uci -q set system.@system[0].zram_size_mb='128'
fi
if [ -z "$(uci -q get system.@system[0].zram_comp_algo)" ]; then
	uci -q set system.@system[0].zram_comp_algo='lz4'
fi
if [ -z "$(uci -q get system.@system[0].zram_priority)" ]; then
	uci -q set system.@system[0].zram_priority='100'
fi
uci -q commit system

# 2. Firewall4 FullCone 默认开启，且确保不启用与 nft_fullcone 冲突的 fw4 flow_offloading
if uci -q get firewall.@defaults[0] >/dev/null; then
	[ -n "$(uci -q get firewall.@defaults[0].fullcone)" ] || uci -q set firewall.@defaults[0].fullcone='1'
	uci -q set firewall.@defaults[0].flow_offloading='0'
	uci -q set firewall.@defaults[0].flow_offloading_hw='0'
	uci -q commit firewall
fi

# 3. Nikki (mihomo) 256MB 内存软上限（仅在未配置时写入）
if uci -q get nikki.procd >/dev/null; then
	[ -n "$(uci -q get nikki.procd.env_go_mem_limit)" ] || uci -q set nikki.procd.env_go_mem_limit='72MiB'
	uci -q commit nikki
fi

exit 0
UCIDEF
chmod +x files/etc/uci-defaults/99-mt7981-256m-tune
sh -n files/etc/uci-defaults/99-mt7981-256m-tune

# ---------------------------------------------------------
# 9. 内置一键诊断工具 /usr/bin/check-nat-upnp
#    刷机后可 SSH 执行 check-nat-upnp 快速核验 UPnP / FullCone / 内存状态
# ---------------------------------------------------------
cat > files/usr/bin/check-nat-upnp << 'DIAG'
#!/bin/sh

echo "================ 1. RAM & ZRAM ================"
free -m
[ -x /etc/init.d/zram ] && /etc/init.d/zram status 2>/dev/null | head -n 20 || true
echo "swappiness=$(cat /proc/sys/vm/swappiness 2>/dev/null) min_free_kbytes=$(cat /proc/sys/vm/min_free_kbytes 2>/dev/null) conntrack=$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null)/$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null)"

echo ""
echo "================ 2. UPnP (miniupnpd) ================"
echo "UCI enabled=$(uci -q get upnpd.config.enabled) allow_private=$(uci -q get upnpd.config.ext_allow_private_ipv4) use_stun=$(uci -q get upnpd.config.use_stun)"
if pidof miniupnpd >/dev/null 2>&1; then
	echo "miniupnpd: RUNNING (pid: $(pidof miniupnpd))"
else
	echo "miniupnpd: STOPPED"
fi
[ -f /var/etc/miniupnpd.conf ] && grep -E '^(ext_ifname|listening_ip|ext_allow_private_ipv4|ext_perform_stun|port)=' /var/etc/miniupnpd.conf || true
nft list chain inet fw4 upnp_prerouting 2>/dev/null | head -n 15 || true

echo ""
echo "================ 3. FullCone NAT & HNAT ================"
echo "UCI firewall: fullcone=$(uci -q get firewall.@defaults[0].fullcone) flow_offloading=$(uci -q get firewall.@defaults[0].flow_offloading) flow_offloading_hw=$(uci -q get firewall.@defaults[0].flow_offloading_hw)"
if [ -r /sys/module/nft_fullcone/refcnt ]; then
	echo "nft_fullcone: LOADED (refcnt=$(cat /sys/module/nft_fullcone/refcnt))"
else
	echo "nft_fullcone: NOT LOADED"
fi
nft list chain inet fw4 dstnat_wan 2>/dev/null || true
nft list chain inet fw4 srcnat_wan 2>/dev/null || true
if [ -r /sys/kernel/debug/hnat/hook_toggle ]; then
	echo "MTK HNAT hook_toggle: $(cat /sys/kernel/debug/hnat/hook_toggle 2>/dev/null)"
fi

echo ""
echo "================ 4. WAN IP & 代理劫持检查 ================"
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
	echo "⚠️ Nikki (mihomo) 正在运行：udp_mode=$(uci -q get nikki.proxy.udp_mode) bypass_cn=$(uci -q get nikki.proxy.bypass_china_mainland_ip)（被代理接管的 UDP 流量不走路由器 FullCone，会显示 NAT3）"
fi
if pidof sing-box >/dev/null 2>&1; then
	echo "⚠️ HomeProxy (sing-box) 正在运行：TUN 接管的 UDP 流量不走路由器 FullCone，测试 NAT1 时请先关闭代理或绕过 STUN 目标"
fi
DIAG
chmod +x files/usr/bin/check-nat-upnp
sh -n files/usr/bin/check-nat-upnp

echo "✅ MT7981 (256MB RAM) 专项优化全部部署完成"
