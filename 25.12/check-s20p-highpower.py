#!/usr/bin/env python3
"""Validate S20P radio, SONiC FullCone NAT patches, common net fixes, and selected apps."""
import pathlib
import sys

FORBIDDEN_PACKAGES = {
    'kmod-nft-fullcone',
    'kmod-ipt-fullconenat',
    'luci-app-ikoolproxy',
    'koolproxy',
    'luci-app-oaf',
    'appfilter',
    'kmod-oaf',
}

SONIC_PATCH_CHECKS = {
    'target/linux/generic/hack-6.12/984-add-sonic-fullcone-support.patch': (
        'result->dst.dir = IP_CT_DIR_ORIGINAL;',
        'nf_nat_manip_src_locks',
    ),
    'target/linux/generic/hack-6.12/986-add-sonic-fullcone-to-nft.patch': (
        'NFPROTO_UNSPEC',
        'nft_fullcone_init',
    ),
    'target/linux/generic/hack-6.12/987-sonic-fullcone-fix-races-and-drops.patch': (
        'nf_nat_3_tuple_taken',
        'nf_nat_used_3_tuple',
    ),
    'package/network/config/firewall4/patches/001-firewall4-add-support-for-fullcone-nat.patch': (
        'to :1024-65535',
        'FULLCONE_PROTOS',
    ),
    'package/network/config/firewall4/patches/002-firewall4-zone-fullcone-default-on.patch': (
        'counter fullcone',
    ),
    'package/network/utils/nftables/patches/003-nftables-handle-fullcone-in-json-parser-and-optimizer.patch': (
        'NFT_NAT_FULLCONE',
    ),
}


def selections(path):
    result = {}
    for raw in pathlib.Path(path).read_text().splitlines():
        line = raw.split(' #', 1)[0].strip()
        if line.startswith('CONFIG_') and '=' in line:
            key, value = line.split('=', 1)
            result[key.removeprefix('CONFIG_')] = value
    return result


def required_symbols(seed):
    required = {
        'TARGET_mediatek', 'TARGET_mediatek_filogic',
        'TARGET_DEVICE_mediatek_filogic_DEVICE_clx_s20p',
        'PACKAGE_kmod-mediatek_hnat', 'PACKAGE_kmod-mt_wifi',
        'PACKAGE_kmod-warp', 'PACKAGE_kmod-conninfra',
        'MTK_CHIP_MT7986', 'MTK_MT_WIFI_DRIVER_VERSION_7673',
        'MTK_FIRST_IF_IPAILNA', 'MTK_FIRST_IF_EEPROM_FLASH',
        'PACKAGE_luci-app-mtwifi-cfg', 'PACKAGE_firewall4',
        'PACKAGE_kmod-nft-nat', 'PACKAGE_nftables-json',
        'PACKAGE_luci-app-turboacc-mtk',
    }
    for app, packages in {
        'nikki': ('nikki', 'mihomo-meta'),
        'nikki-rs': ('nikki-rs', 'clash-rs'),
        'homeproxy': ('sing-box',),
        'rtp2httpd': ('rtp2httpd',),
        'ddns-go': ('ddns-go',),
        'openlist2': ('openlist2',),
        'samba4': ('samba4-server',),
        'upnp': ('miniupnpd-nftables',),
        'oaf': ('appfilter', 'kmod-oaf'),
    }.items():
        if seed.get('PACKAGE_luci-app-' + app) == 'y':
            required.add('PACKAGE_luci-app-' + app)
            required.update('PACKAGE_' + pkg for pkg in packages)
    for pkg in ('PACKAGE_luci-theme-vantage', 'PACKAGE_luci-app-vantage'):
        if seed.get(pkg) == 'y':
            required.add(pkg)
    return required


def verify_source_tree(tree_path):
    tree = pathlib.Path(tree_path)
    errors = []

    for rel, markers in SONIC_PATCH_CHECKS.items():
        path = tree / rel
        if not path.is_file():
            errors.append(f'Missing SONiC FullCone patch: {rel}')
            continue
        text = path.read_text(encoding='utf-8')
        for marker in markers:
            if marker not in text:
                errors.append(f'Patch {rel} missing expected fix marker: {marker}')

    for pkg in ('miniupnpd', 'luci-app-upnp', 'sing-box', 'luci-app-homeproxy'):
        custom_mk = tree / 'package/custom/luci-app-homeproxy' / pkg / 'Makefile'
        if not custom_mk.is_file():
            errors.append(f'Missing VIKINGYFY package Makefile: {custom_mk}')
        for feed_link in (tree / 'package/feeds').glob(f'*/{pkg}'):
            errors.append(f'Duplicate feed symlink still present: {feed_link}')

    upnp_init = tree / 'package/custom/luci-app-homeproxy/miniupnpd/files/miniupnpd.init'
    if not upnp_init.is_file() or 'ext_perform_stun=allow-filtered' not in upnp_init.read_text(encoding='utf-8'):
        errors.append(f'miniupnpd.init missing ext_perform_stun=allow-filtered fix: {upnp_init}')

    nikki_conf = tree / 'package/custom/nikki/nikki/files/nikki.conf'
    if not nikki_conf.is_file():
        errors.append(f'Missing nikki.conf: {nikki_conf}')
    else:
        nikki_text = nikki_conf.read_text(encoding='utf-8')
        if 'services/miniupnpd' not in nikki_text:
            errors.append(f'nikki.conf missing services/miniupnpd cgroup bypass: {nikki_conf}')
        if "option 'bypass_china_mainland_ip' '1'" not in nikki_text:
            errors.append(f"nikki.conf missing bypass_china_mainland_ip='1': {nikki_conf}")

    common_uci = tree / 'files/etc/uci-defaults/98-common-net-ipv6-upnp'
    if not common_uci.is_file():
        errors.append(f'Missing runtime file: {common_uci}')
    else:
        uci_text = common_uci.read_text(encoding='utf-8')
        for marker in ("ip6assign='56'", "ext_allow_private_ipv4='1'", "ipv6_disable='1'"):
            if marker not in uci_text:
                errors.append(f'{common_uci} missing marker: {marker}')

    if not (tree / 'files/usr/bin/check-nat-upnp').is_file():
        errors.append('Missing runtime diagnostic tool: files/usr/bin/check-nat-upnp')

    sysctl_file = tree / 'files/etc/sysctl.d/99-proxy-optimize.conf'
    if not sysctl_file.is_file():
        errors.append(f'Missing sysctl file: {sysctl_file}')
    elif 'net.netfilter.nf_conntrack_max=65536' not in sysctl_file.read_text(encoding='utf-8'):
        errors.append(f'{sysctl_file} missing net.netfilter.nf_conntrack_max=65536')

    wifi_uci = tree / 'files/etc/uci-defaults/99-mtwifi-default-enable'
    if not wifi_uci.is_file():
        errors.append(f'Missing Wi-Fi default-enable script: {wifi_uci}')
    else:
        wifi_text = wifi_uci.read_text(encoding='utf-8')
        for marker in ('ensure_mtwifi_band', "disabled='0'"):
            if marker not in wifi_text:
                errors.append(f'{wifi_uci} missing marker: {marker}')

    mtwifi_uc = tree / 'package/mtk/applications/mtwifi-cfg-ucode/files/lib/wifi/mtwifi.uc'
    if not mtwifi_uc.is_file():
        errors.append(f'Missing mtwifi.uc: {mtwifi_uc}')
    elif '"disabled": 0' not in mtwifi_uc.read_text(encoding='utf-8'):
        errors.append(f'{mtwifi_uc} missing "disabled": 0 default')

    vantage_uci = tree / 'files/etc/uci-defaults/zzz-vantage-default-theme'
    if not vantage_uci.is_file():
        errors.append(f'Missing Vantage default-theme script: {vantage_uci}')
    elif "luci.main.mediaurlbase='/luci-static/vantage'" not in vantage_uci.read_text(encoding='utf-8'):
        errors.append(f"{vantage_uci} missing luci.main.mediaurlbase='/luci-static/vantage'")

    if errors:
        raise SystemExit('\n'.join(errors))


def main():
    if len(sys.argv) < 4 or len(sys.argv) > 5:
        raise SystemExit(f'Usage: {sys.argv[0]} <config|image> <target> <seed_path> [tree_path]')
    mode, target, seed_path = sys.argv[1:4]
    tree_path = sys.argv[4] if len(sys.argv) == 5 else None
    required = required_symbols(selections(seed_path))
    if mode == 'config':
        config = selections(target)
        missing = sorted(key for key in required if config.get(key) != 'y')
        if missing:
            raise SystemExit('Missing enabled configuration: ' + ', '.join(missing))
        conflicts = sorted(
            'PACKAGE_' + pkg
            for pkg in FORBIDDEN_PACKAGES
            if config.get('PACKAGE_' + pkg) in ('y', 'm')
        )
        if conflicts:
            raise SystemExit('Forbidden packages enabled: ' + ', '.join(conflicts))
        if tree_path:
            verify_source_tree(tree_path)
        print(f'S20P highpower: {len(required)} required selections retained')
    elif mode == 'image':
        root = pathlib.Path(target)
        images = list(root.glob('*clx_s20p*sysupgrade*.bin'))
        if len(images) != 1 or images[0].stat().st_size == 0:
            raise SystemExit('Expected exactly one nonempty S20P sysupgrade image')
        manifests = list(root.glob('*clx_s20p*.manifest'))
        if not manifests:
            manifests = list(root.glob('*.manifest'))
        if len(manifests) != 1:
            raise SystemExit('Expected one S20P or single-device target manifest')
        packages = {line.split(' - ', 1)[0] for line in manifests[0].read_text().splitlines()}
        wanted = {key.removeprefix('PACKAGE_') for key in required if key.startswith('PACKAGE_')}
        missing = sorted(wanted - packages)
        if missing:
            raise SystemExit('Manifest missing packages: ' + ', '.join(missing))
        unexpected = sorted(FORBIDDEN_PACKAGES & packages)
        if unexpected:
            raise SystemExit('Manifest contains forbidden packages: ' + ', '.join(unexpected))
        if tree_path:
            tree = pathlib.Path(tree_path)
            rootfs_dirs = list((tree / 'build_dir').glob('target-*/root-mediatek'))
            if not rootfs_dirs:
                raise SystemExit('Missing target root-mediatek directory under build_dir')
            wifi_defaults = [d / 'etc/uci-defaults/99-mtwifi-default-enable' for d in rootfs_dirs if (d / 'etc/uci-defaults/99-mtwifi-default-enable').is_file()]
            if len(wifi_defaults) != 1:
                raise SystemExit(f'Expected 99-mtwifi-default-enable in target rootfs, got {wifi_defaults}')
            vantage_defaults = [d / 'etc/uci-defaults/zzz-vantage-default-theme' for d in rootfs_dirs if (d / 'etc/uci-defaults/zzz-vantage-default-theme').is_file()]
            if len(vantage_defaults) != 1:
                raise SystemExit(f'Expected zzz-vantage-default-theme in target rootfs, got {vantage_defaults}')
            vantage_dirs = [d / 'www/luci-static/vantage' for d in rootfs_dirs if (d / 'www/luci-static/vantage').is_dir()]
            if not vantage_dirs:
                raise SystemExit('Expected www/luci-static/vantage directory in target rootfs')
        print(f'Image {images[0].name}: {images[0].stat().st_size} bytes; {len(wanted)} required packages verified')
    else:
        raise SystemExit('Mode must be config or image')


if __name__ == '__main__':
    main()
