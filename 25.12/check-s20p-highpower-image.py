#!/usr/bin/env python3
"""Check the S20P high-power image, package manifest, and installed EEPROM."""
import hashlib
import pathlib
import sys

EEPROM_NAME = 'MT7986_iPAiLNA_EEPROM_AX6000.bin'
EEPROM_SIZE = 2097152
EEPROM_SHA256 = '38fed45fdf32c682790e1a200101bd0bab34340cfa3952cb0b558942c523a0f2'

root = pathlib.Path(sys.argv[1])
images = list(root.glob('*clx_s20p*sysupgrade*.bin'))
if len(images) != 1 or images[0].stat().st_size == 0:
    raise SystemExit(f'Expected one nonempty S20P sysupgrade image, found {images}')
manifests = list(root.glob('*clx_s20p*.manifest'))
if not manifests:
    manifests = list(root.glob('*.manifest'))
if len(manifests) != 1:
    raise SystemExit(f'Expected one S20P or target manifest, found {manifests}')
packages = {line.split(' - ', 1)[0] for line in manifests[0].read_text().splitlines()}
required = {
    'kmod-mt_wifi', 'kmod-warp', 'kmod-conninfra',
    'kmod-mediatek_hnat', 'kmod-nft-nat',
    'firewall4', 'nftables-json', 'luci-app-turboacc-mtk',
    'luci-app-mtwifi-cfg',
    'luci-app-ikoolproxy', 'koolproxy', 'iptables-nft', 'ipset',
    'luci-app-ddns-go', 'ddns-go',
    'luci-app-nikki', 'nikki', 'mihomo-meta',
    'luci-app-rtp2httpd', 'rtp2httpd',
    'luci-app-samba4', 'autosamba', 'samba4-server',
    'luci-app-oaf', 'appfilter', 'kmod-oaf',
    'luci-app-homeproxy', 'sing-box',
    'luci-app-upnp', 'miniupnpd-nftables',
    'luci-theme-vantage', 'luci-app-vantage',
}
forbidden = {'kmod-nft-fullcone', 'kmod-ipt-fullconenat', 'luci-app-nikki-rs', 'nikki-rs', 'clash-rs'}

missing = sorted(required - packages)
if missing:
    raise SystemExit('Manifest missing packages: ' + ', '.join(missing))
unexpected = sorted(forbidden & packages)
if unexpected:
    raise SystemExit('Manifest contains conflicting FullCone packages: ' + ', '.join(unexpected))

if len(sys.argv) >= 3:
    tree = pathlib.Path(sys.argv[2])
    candidates = list((tree / 'build_dir').glob('target-*/root-mediatek/lib/firmware/' + EEPROM_NAME))
    if len(candidates) != 1:
        raise SystemExit(f'Expected one installed EEPROM in target rootfs, got {candidates}')
    data = candidates[0].read_bytes()
    if len(data) != EEPROM_SIZE or hashlib.sha256(data).hexdigest() != EEPROM_SHA256:
        raise SystemExit(f'Unexpected installed high-power EEPROM contents: {candidates[0]}')
    wifi_defaults = list((tree / 'build_dir').glob('target-*/root-mediatek/etc/uci-defaults/99-mtwifi-default-enable'))
    if len(wifi_defaults) != 1:
        raise SystemExit(f'Expected 99-mtwifi-default-enable in target rootfs, got {wifi_defaults}')

print(f'Image: {images[0]} ({images[0].stat().st_size} bytes); verified {len(required)} packages in {manifests[0]}')
