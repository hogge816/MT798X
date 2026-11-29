#!/usr/bin/env python3
"""Audit resolved OpenWrt .config and patched source tree for 25.12 MT7981 (256MB RAM)."""
import pathlib
import sys


REQUIRED_CONFIG = [
    "CONFIG_TARGET_mediatek_filogic=y",
    "CONFIG_PACKAGE_firewall4=y",
    "CONFIG_PACKAGE_kmod-nft-fullcone=y",
    "CONFIG_PACKAGE_miniupnpd-nftables=y",
    "CONFIG_PACKAGE_luci-app-upnp=y",
    "CONFIG_PACKAGE_luci-app-turboacc-mtk=y",
    "CONFIG_PACKAGE_luci-app-nikki=y",
    "CONFIG_PACKAGE_luci-app-homeproxy=y",
    "CONFIG_PACKAGE_sing-box=y",
    "CONFIG_PACKAGE_zram-swap=y",
    "CONFIG_PACKAGE_kmod-zram=y",
    "CONFIG_KERNEL_SWAP=y",
    "CONFIG_KERNEL_ZRAM_BACKEND_LZ4=y",
    "CONFIG_KERNEL_ZRAM_DEF_COMP_LZ4=y",
    "CONFIG_MTK_MEMORY_SHRINK=y",
    "CONFIG_MTK_MEMORY_SHRINK_AGGRESS=y",
]

FORBIDDEN_CONFIG = [
    "CONFIG_KERNEL_DEBUG_INFO_BTF=y",
    "CONFIG_KERNEL_MEMCG=y",
    "CONFIG_KERNEL_XDP_SOCKETS=y",
    "CONFIG_PACKAGE_bpftool=y",
    "CONFIG_PACKAGE_kmod-fs-ksmbd=y",
    "CONFIG_PACKAGE_blockd=y",
    "CONFIG_PACKAGE_miniupnpd-iptables=y",
    "CONFIG_PACKAGE_kmod-ipt-nat=y",
    "CONFIG_PACKAGE_kmod-ebtables=y",
]


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <openwrt_root>", file=sys.stderr)
        return 2

    root = pathlib.Path(sys.argv[1])
    cfg_path = root / ".config"
    if not cfg_path.is_file():
        print(f"FAIL: missing {cfg_path}", file=sys.stderr)
        return 1

    lines = set(cfg_path.read_text(encoding="utf-8").splitlines())
    errors = []

    for sym in REQUIRED_CONFIG:
        if sym not in lines:
            errors.append(f"Missing required config symbol: {sym}")

    for sym in FORBIDDEN_CONFIG:
        if sym in lines:
            errors.append(f"Forbidden memory/conflict symbol enabled: {sym}")

    # Verify VIKINGYFY deduplication succeeded (no feed copies shadowing custom packages)
    dedup_pkgs = ["miniupnpd", "luci-app-upnp", "sing-box", "luci-app-homeproxy"]
    for pkg in dedup_pkgs:
        custom_mk = root / "package/custom/luci-app-homeproxy" / pkg / "Makefile"
        if not custom_mk.is_file():
            errors.append(f"Missing VIKINGYFY package Makefile: {custom_mk}")
        for feed_link in (root / "package/feeds").glob(f"*/{pkg}"):
            errors.append(f"Duplicate feed symlink still present: {feed_link}")

    # Verify miniupnpd allow-filtered STUN fix
    upnp_init = root / "package/custom/luci-app-homeproxy/miniupnpd/files/miniupnpd.init"
    if not upnp_init.is_file() or "ext_perform_stun=allow-filtered" not in upnp_init.read_text(encoding="utf-8"):
        errors.append(f"miniupnpd.init missing ext_perform_stun=allow-filtered fix: {upnp_init}")

    # Verify fullconenat-nft patch 011
    fc_patch = root / "package/network/utils/fullconenat-nft/patches/011-honour-port-range-and-flags.patch"
    if not fc_patch.is_file():
        errors.append(f"Missing fullconenat-nft patch: {fc_patch}")

    # Verify runtime files
    for rel in [
        "files/etc/sysctl.d/99-proxy-optimize.conf",
        "files/etc/uci-defaults/99-mt7981-256m-tune",
        "files/usr/bin/check-nat-upnp",
    ]:
        if not (root / rel).is_file():
            errors.append(f"Missing runtime file: {rel}")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print("OK: 25.12 MT7981 config, UPnP, FullCone, and 256MB RAM checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
