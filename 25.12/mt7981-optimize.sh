#!/bin/bash
# MT7981 (256MB RAM) 25.12 dedicated optimization & fix script.
# Run from the OpenWrt source root AFTER diy-part1.sh / diy-part2.sh / diy-partX.sh / Align Go
# and BEFORE make defconfig.
# Kept separate from shared 25.12/diy-part{1,2}.sh so MT7986/S20P builds keep their own sysctl/kernel options.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

echo "=========================================="
echo "执行 MT7981 (256MB RAM) 专项修复与优化脚本"
echo "=========================================="

# 1. 通用修复：VIKINGYFY 去重、miniupnpd allow-filtered、Nikki 绕过、LAN IPv6 (ip6assign=56)、check-nat-upnp
bash -e "$SCRIPT_DIR/common-net-fix.sh"

# 2. 清理 25.12/diy-part2.sh 面向 daed 追加的内核选项（MT7981 未启用 daed）
#    移除 NF_CONNTRACK_TIMESTAMP/LABELS 可显著减小每条 nf_conn slab 内存占用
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

# 3. 为 256MB RAM 注入 Go 服务内存软上限（GOGC / GOMEMLIMIT）
#    防止 Go 堆懒回收触发 OOM Killer 误杀 miniupnpd / dnsmasq / uhttpd
VIKING_DIR="package/custom/luci-app-homeproxy"
HP_INIT="$VIKING_DIR/luci-app-homeproxy/root/etc/init.d/homeproxy"
if [ -f "$HP_INIT" ]; then
  python3 - "$HP_INIT" <<'PY'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
if "GOMEMLIMIT=72MiB" in text:
    print(f">>> homeproxy.init 已包含 GOMEMLIMIT 限制: {path}")
    raise SystemExit(0)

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

# 4. 覆写 256MB RAM 专用 sysctl（ZRAM / VM / Conntrack / 缓冲区）
#    覆盖 25.12/diy-part2.sh 的通用 99-proxy-optimize.conf
mkdir -p files/etc/sysctl.d files/etc/uci-defaults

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
# Conntrack（兼顾 256MB slab 占用与 FullCone NAT 映射稳定性）
# ---------------------------------------------------------
net.netfilter.nf_conntrack_max=32768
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

# 5. 首启 256MB 内存优化脚本（ZRAM 128MB LZ4 + Nikki 堆上限）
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

# 2. Nikki (mihomo) 256MB 内存软上限（仅在未配置时写入）
if uci -q get nikki.procd >/dev/null; then
	[ -n "$(uci -q get nikki.procd.env_go_mem_limit)" ] || uci -q set nikki.procd.env_go_mem_limit='72MiB'
	uci -q commit nikki
fi

exit 0
UCIDEF
chmod 0755 files/etc/uci-defaults/99-mt7981-256m-tune
sh -n files/etc/uci-defaults/99-mt7981-256m-tune

echo "✅ MT7981 (256MB RAM) 专项优化全部部署完成"
