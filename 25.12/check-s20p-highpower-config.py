#!/usr/bin/env python3
"""Validate S20P high-power radio, SONiC FullCone NAT patches, and selected apps."""
import hashlib
import pathlib
import sys

EEPROM_NAME = 'MT7986_iPAiLNA_EEPROM_AX6000.bin'
EEPROM_BUNDLE = 'mt7986-fw-20240823'
EEPROM_SIZE = 2097152
EEPROM_SHA256 = '38fed45fdf32c682790e1a200101bd0bab34340cfa3952cb0b558942c523a0f2'

required = (
    'TARGET_mediatek', 'TARGET_mediatek_filogic',
    'TARGET_DEVICE_mediatek_filogic_DEVICE_clx_s20p',
    'PACKAGE_kmod-mediatek_hnat', 'PACKAGE_kmod-mt_wifi',
    'PACKAGE_kmod-warp', 'PACKAGE_kmod-conninfra',
    'MTK_CHIP_MT7986', 'MTK_MT_WIFI_DRIVER_VERSION_7673',
    'MTK_MT_WIFI_MT7986_20240823',
    'MTK_FIRST_IF_IPAILNA', 'MTK_FIRST_IF_EEPROM_FLASH',
    'MTK_WIFI_FW_BIN_LOAD',
    'PACKAGE_luci-app-mtwifi-cfg',
    'PACKAGE_firewall4', 'PACKAGE_kmod-nft-nat',
    'PACKAGE_nftables-json', 'PACKAGE_luci-app-turboacc-mtk',
    # Requested applications & runtime dependencies
    'PACKAGE_luci-app-ikoolproxy', 'PACKAGE_koolproxy',
    'PACKAGE_iptables-nft', 'PACKAGE_ipset', 'PACKAGE_dnsmasq_full_ipset',
    'PACKAGE_luci-app-ddns-go', 'PACKAGE_ddns-go',
    'PACKAGE_luci-app-nikki', 'PACKAGE_nikki', 'PACKAGE_mihomo-meta',
    'PACKAGE_luci-app-rtp2httpd', 'PACKAGE_rtp2httpd',
    'PACKAGE_luci-app-samba4', 'PACKAGE_autosamba',
    'PACKAGE_luci-app-oaf', 'PACKAGE_appfilter', 'PACKAGE_kmod-oaf',
    'PACKAGE_luci-app-homeproxy', 'PACKAGE_sing-box',
    'PACKAGE_miniupnpd-nftables', 'PACKAGE_luci-app-upnp',
    # Requested theme & config app
    'PACKAGE_luci-theme-vantage', 'PACKAGE_luci-app-vantage',
)

forbidden = (
    'MTK_MT_WIFI_MT7986_20260601',
    # SONiC FullCone registers the "fullcone" expression inside nft_masq.ko;
    # enabling kmod-nft-fullcone alongside it causes an expression conflict.
    'PACKAGE_kmod-nft-fullcone',
    'PACKAGE_kmod-ipt-fullconenat',
    # Mutually exclusive with luci-app-nikki
    'PACKAGE_luci-app-nikki-rs',
    'PACKAGE_nikki-rs',
    'PACKAGE_clash-rs',
)


def parse_config(path):
    config = {}
    for line in pathlib.Path(path).read_text().splitlines():
        if line.startswith('CONFIG_') and '=' in line:
            key, value = line.split('=', 1)
            if key in config:
                raise SystemExit(f'Duplicate configuration: {key}')
            config[key] = value
    return config


def verify_source_tree(tree_path):
    tree = pathlib.Path(tree_path)
    patch_checks = {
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
        'package/mtk/drivers/mt_wifi/patches-7673/048-prefer-highpower-bin-eeprom.patch': (
            'prefer_bin_eeprom_id',
        ),
    }
    for rel, markers in patch_checks.items():
        path = tree / rel
        if not path.is_file():
            raise SystemExit(f'Missing required upstream patch: {rel}')
        text = path.read_text()
        for marker in markers:
            if marker not in text:
                raise SystemExit(f'Patch {rel} missing expected fix marker: {marker}')

    eeprom = tree / 'package/mtk/drivers/mt_wifi/files' / EEPROM_BUNDLE / EEPROM_NAME
    if not eeprom.is_file():
        raise SystemExit(f'Missing high-power EEPROM blob: {eeprom}')
    data = eeprom.read_bytes()
    if len(data) != EEPROM_SIZE or hashlib.sha256(data).hexdigest() != EEPROM_SHA256:
        raise SystemExit(f'Unexpected high-power EEPROM contents: {eeprom}')


def main():
    config = parse_config(sys.argv[1])
    missing = [key for key in required if config.get('CONFIG_' + key) != 'y']
    if missing:
        raise SystemExit('Missing or disabled: ' + ', '.join(missing))

    expected_bundle = f'"{EEPROM_BUNDLE}"'
    if config.get('CONFIG_MTK_MT_WIFI_FIRMWARE_PATH_MT7986') != expected_bundle:
        raise SystemExit(
            'Unexpected CONFIG_MTK_MT_WIFI_FIRMWARE_PATH_MT7986='
            f"{config.get('CONFIG_MTK_MT_WIFI_FIRMWARE_PATH_MT7986')!r}, expected {expected_bundle!r}"
        )

    conflicts = [key for key in forbidden if config.get('CONFIG_' + key) in ('y', 'm')]
    if conflicts:
        raise SystemExit('Conflicting symbols enabled: ' + ', '.join(conflicts))

    if len(sys.argv) >= 3:
        verify_source_tree(sys.argv[2])

    print(
        f'S20P high-power configuration: {len(required)} required symbols enabled, '
        'SONiC FullCone NAT fixes and high-power EEPROM verified'
    )


if __name__ == '__main__':
    main()
