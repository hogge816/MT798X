# S20P high-power radio configuration

High-power and standard S20P 25.12 builds are now unified in
`.github/workflows/25.12-clx-s20p.yml` via the `highpower` `workflow_dispatch`
input (default `true`).

- When `highpower=true` (default), the workflow appends `s20p-highpower.config`
  before `make defconfig`, producing `25.12-clx-s20p-highpower` with the 2 MB
  high-power radio EEPROM bundle.
- When `highpower=false`, the workflow keeps the standard onboard EEPROM path
  (`mt7986-fw-20260601`), producing `25.12-clx-s20p` while retaining the same
  SONiC FullCone NAT1, default Wi-Fi, and Vantage UI configuration.

## Verified configuration gap

- `hxlls/ci-immo/configs/base.config` selects
  `CONFIG_MTK_MT_WIFI_MT7986_20240823=y` and firmware path
  `mt7986-fw-20240823`.
- The previously published S20P resolved configuration selected `20260601`.
- In source revision `072cd385386b5b7becad12b5c072d7ee2de01bf7`, the
  2,097,152-byte `MT7986_iPAiLNA_EEPROM_AX6000.bin` exists only in the
  `20240823` bundle. Its SHA-256 is
  `38fed45fdf32c682790e1a200101bd0bab34340cfa3952cb0b558942c523a0f2`.
- `package/mtk/drivers/mt_wifi/Makefile` installs the selected firmware
  directory. Patch `048-prefer-highpower-bin-eeprom.patch` checks for a BIN
  larger than the normal 4096-byte table and then invokes the BIN loader.
  Selecting `20260601` therefore omitted this high-power BIN from packaging.
- The source's N60 Pro defconfig is internally inconsistent: it selects the
  `20240823` choice but writes a `20260601` derived path. Use the resolved
  config and actual packaged files, not that string as a reference.

The overlay matches the reference CI's bundle and keeps MT7986 iPA/iLNA,
flash EEPROM, firmware BIN loading, and driver 7.6.7.3. It does not change the
ordinary build or write calibration data into the device's flash partition.
The high-power driver loads the bundled table instead of the onboard table;
S20P radio behavior, calibration compatibility and actual transmit power must
be verified on hardware. The original profile is named for N60 Pro, while the
reference CI also selects S20P/S20L; successful compilation alone does not
establish their RF equivalence.

Before publishing high-power builds, `check-s20p-power-table.py` verifies the
resolved choices, the loader patch, the source BIN and the installed target-rootfs
BIN, and the workflow publishes `power-table-verification.json` alongside the
firmware.
