#!/usr/bin/env python3
"""Audit resolved OpenWrt .config and patched source tree for 25.12 MT7981 (SONiC FullCone + 256MB RAM)."""
import pathlib
import sys


REQUIRED_CONFIG = [
    "CONFIG_TARGET_mediatek_filogic=y",
    "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_jcg_q30-pro=y",
    "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_xiaomi_mi-router-wr30u-ubootmod=y",
    "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_xiaomi_mi-router-wr30u-stock=y",
    "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_xiaomi_mi-router-wr30u-mtkuboot=y",
    "CONFIG_PACKAGE_firewall4=y",
    "CONFIG_PACKAGE_kmod-nft-nat=y",
    "CONFIG_PACKAGE_nftables-json=y",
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
    # SONiC FullCone registers the "fullcone" expression inside nft_masq.ko;
    # enabling kmod-nft-fullcone alongside it causes an expression conflict.
    "CONFIG_PACKAGE_kmod-nft-fullcone=y",
    "CONFIG_PACKAGE_kmod-ipt-fullconenat=y",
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

SONIC_PATCH_CHECKS = {
    "target/linux/generic/hack-6.12/984-add-sonic-fullcone-support.patch": (
        "result->dst.dir = IP_CT_DIR_ORIGINAL;",
        "nf_nat_manip_src_locks",
    ),
    "target/linux/generic/hack-6.12/986-add-sonic-fullcone-to-nft.patch": (
        "NFPROTO_UNSPEC",
        "nft_fullcone_init",
    ),
    "target/linux/generic/hack-6.12/987-sonic-fullcone-fix-races-and-drops.patch": (
        "nf_nat_3_tuple_taken",
        "nf_nat_used_3_tuple",
    ),
    "package/network/config/firewall4/patches/001-firewall4-add-support-for-fullcone-nat.patch": (
        "to :1024-65535",
        "FULLCONE_PROTOS",
    ),
    "package/network/config/firewall4/patches/002-firewall4-zone-fullcone-default-on.patch": (
        "counter fullcone",
    ),
    "package/network/utils/nftables/patches/003-nftables-handle-fullcone-in-json-parser-and-optimizer.patch": (
        "NFT_NAT_FULLCONE",
    ),
}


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

    # Verify SONiC FullCone patches
    for rel, markers in SONIC_PATCH_CHECKS.items():
        path = root / rel
        if not path.is_file():
            errors.append(f"Missing SONiC FullCone patch: {rel}")
            continue
        text = path.read_text(encoding="utf-8")
        for marker in markers:
            if marker not in text:
                errors.append(f"Patch {rel} missing expected fix marker: {marker}")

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

    # Verify Nikki default config bypasses
    nikki_conf = root / "package/custom/nikki/nikki/files/nikki.conf"
    if not nikki_conf.is_file():
        errors.append(f"Missing nikki.conf: {nikki_conf}")
    else:
        nikki_text = nikki_conf.read_text(encoding="utf-8")
        if "services/miniupnpd" not in nikki_text:
            errors.append(f"nikki.conf missing services/miniupnpd cgroup bypass: {nikki_conf}")
        if "option 'bypass_china_mainland_ip' '1'" not in nikki_text:
            errors.append(f"nikki.conf missing bypass_china_mainland_ip='1': {nikki_conf}")

    # Verify runtime files and key markers
    common_uci = root / "files/etc/uci-defaults/98-common-net-ipv6-upnp"
    if not common_uci.is_file():
        errors.append(f"Missing runtime file: {common_uci}")
    else:
        uci_text = common_uci.read_text(encoding="utf-8")
        for marker in ("ip6assign='56'", "ext_allow_private_ipv4='1'", "ipv6_disable='1'"):
            if marker not in uci_text:
                errors.append(f"{common_uci} missing marker: {marker}")

    for rel in [
        "files/etc/uci-defaults/99-mt7981-256m-tune",
        "files/etc/sysctl.d/99-proxy-optimize.conf",
        "files/usr/bin/check-nat-upnp",
    ]:
        if not (root / rel).is_file():
            errors.append(f"Missing runtime file: {rel}")

    sysctl_file = root / "files/etc/sysctl.d/99-proxy-optimize.conf"
    if sysctl_file.is_file() and "net.netfilter.nf_conntrack_max=32768" not in sysctl_file.read_text(encoding="utf-8"):
        errors.append(f"{sysctl_file} missing net.netfilter.nf_conntrack_max=32768")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print("OK: 25.12 MT7981 config, SONiC FullCone, UPnP, IPv6 PD, and 256MB RAM checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
