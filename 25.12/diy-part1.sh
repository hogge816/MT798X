#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part1.sh
# Description: OpenWrt DIY script part 1 (Before Update feeds)
#
# Copyright (c) 2019-2024 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#

mkdir -p package/custom

# 科学插件
# Passwall
# rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}
# git clone --depth=1 https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git package/custom/passwall-packages
rm -rf feeds/luci/applications/luci-app-passwall
git clone --depth=1 https://github.com/Openwrt-Passwall/openwrt-passwall.git package/custom/passwall
git clone --depth=1 https://github.com/Openwrt-Passwall/openwrt-passwall2.git package/custom/passwall2

# OpenClash
rm -rf feeds/luci/applications/luci-app-openclash
git clone --depth=1 -b master https://github.com/vernesong/OpenClash.git package/custom/openclash

# Nikki / Momo
git clone --depth=1 https://github.com/nikkinikki-org/OpenWrt-nikki.git package/custom/nikki

# Nikki-rs / clash-rs（仓库包含三个独立 OpenWrt 包，需展开到 package/custom 顶层）
NIKKI_RS_SRC="package/custom/.nikki-rs-src"
rm -rf "$NIKKI_RS_SRC" package/custom/nikki-rs package/custom/luci-app-nikki-rs package/custom/clash-rs
git clone --depth=1 https://github.com/CHKayanami/OpenWrt-nikki-rs.git "$NIKKI_RS_SRC"
for pkg in nikki-rs luci-app-nikki-rs clash-rs; do
  cp -a "$NIKKI_RS_SRC/$pkg" "package/custom/$pkg"
done
rm -rf "$NIKKI_RS_SRC"

git clone --depth=1 https://github.com/nikkinikki-org/OpenWrt-momo.git package/custom/momo

# Daed
git clone --depth=1 https://github.com/QiuSimons/luci-app-honk.git package/custom/daed-honk
# git clone --depth=1 https://github.com/breeze303/openwrt-honk.git package/custom/daed-honk

git clone --depth=1 -b kix https://github.com/QiuSimons/luci-app-daed.git package/custom/daed
# git clone --depth=1 -b master https://github.com/QiuSimons/luci-app-daed.git package/custom/daed

#homeproxy
git clone --depth=1 https://github.com/VIKINGYFY/packages.git package/custom/luci-app-homeproxy
# 添加 vmlinux-btf 模块
git clone --depth=1 https://github.com/QiuSimons/vmlinux-btf.git package/custom/vmlinux-btf

git clone --depth=1 https://github.com/kenzok8/openwrt-daede.git package/custom/daede

# SSR+
# git clone --depth=1 https://github.com/fw876/helloworld.git package/custom/ssrp

# 功能插件
git clone --depth=1 https://github.com/Zerogiven-OpenWRT-Packages/luci-app-podman.git package/custom/podman
git clone --depth=1 https://github.com/sirpdboy/luci-app-poweroffdevice.git package/custom/poweroffdevice
git clone --depth=1 https://github.com/isalikai/luci-app-owq-wol.git package/custom/owq-wol
git clone --depth=1 https://github.com/gdy666/luci-app-lucky.git package/custom/lucky
git clone --depth=1 https://github.com/sbwml/luci-app-openlist2.git package/custom/openlist2

git clone --depth=1 https://github.com/stackia/rtp2httpd.git package/custom/rtp2httpd

git clone --depth=1 https://github.com/sirpdboy/luci-app-watchdog.git package/custom/watchdog
git clone --depth=1 https://github.com/sirpdboy/luci-app-taskplan.git package/custom/taskplan
git clone --depth=1 https://github.com/iv7777/luci-app-authshield.git package/custom/authshield
git clone --depth=1 https://github.com/destan19/OpenAppFilter.git package/custom/OpenAppFilter
git clone --depth=1 https://github.com/janvanstiphout/luci-app-accesscontrol.git package/custom/accesscontrol

# iKoolProxy（仓库根目录为 luci-app-ikoolproxy，子目录 koolproxy 需展开到 package/custom 顶层）
IKOOL_DIR="package/custom/.ikoolproxy-src"
rm -rf "$IKOOL_DIR" package/custom/luci-app-ikoolproxy package/custom/koolproxy
git clone --depth=1 https://github.com/ilxp/luci-app-ikoolproxy.git "$IKOOL_DIR"
mv "$IKOOL_DIR/koolproxy" package/custom/koolproxy
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=1/' package/custom/koolproxy/Makefile
mv "$IKOOL_DIR" package/custom/luci-app-ikoolproxy
rm -rf package/custom/luci-app-ikoolproxy/.git
sed -i 's/+wget/+wget-ssl +luci-compat +iptables-nft/g' package/custom/luci-app-ikoolproxy/Makefile

# 升级替换 mosdns
# drop mosdns and v2ray-geodata packages that come with the source
find ./ | grep Makefile | grep v2ray-geodata | xargs rm -f
find ./ | grep Makefile | grep mosdns | xargs rm -f

git clone https://github.com/sbwml/luci-app-mosdns -b v5 package/custom/mosdns
git clone https://github.com/sbwml/v2ray-geodata package/custom/v2ray-geodata

rm -rf feeds/packages/lang/golang
git clone https://github.com/sbwml/packages_lang_golang -b 26.x feeds/packages/lang/golang

# 升级替换 smartdns
WORKINGDIR="`pwd`/feeds/packages/net/smartdns"
mkdir $WORKINGDIR -p
rm $WORKINGDIR/* -fr
wget https://github.com/pymumu/openwrt-smartdns/archive/master.zip -O $WORKINGDIR/master.zip
unzip $WORKINGDIR/master.zip -d $WORKINGDIR
mv $WORKINGDIR/openwrt-smartdns-master/* $WORKINGDIR/
rmdir $WORKINGDIR/openwrt-smartdns-master
rm $WORKINGDIR/master.zip

LUCIBRANCH="master" #更换此变量
WORKINGDIR="`pwd`/feeds/luci/applications/luci-app-smartdns"
mkdir $WORKINGDIR -p
rm $WORKINGDIR/* -fr
wget https://github.com/pymumu/luci-app-smartdns/archive/${LUCIBRANCH}.zip -O $WORKINGDIR/${LUCIBRANCH}.zip
unzip $WORKINGDIR/${LUCIBRANCH}.zip -d $WORKINGDIR
mv $WORKINGDIR/luci-app-smartdns-${LUCIBRANCH}/* $WORKINGDIR/
rmdir $WORKINGDIR/luci-app-smartdns-${LUCIBRANCH}
rm $WORKINGDIR/${LUCIBRANCH}.zip

# VPN
git clone --depth=1 https://github.com/EasyTier/luci-app-easytier.git package/custom/easytier
git clone --depth=1 https://github.com/Tokisaki-Galaxy/luci-app-tailscale-community.git package/custom/tailscale-community

# 主题
git clone --depth=1 -b openwrt-25.12 https://github.com/sbwml/luci-theme-argon.git package/custom/luci-theme-argon
# Vantage 主题与 LuCI 应用位于同一个仓库
VANTAGE_DIR="package/custom/vantage-src"
rm -rf "$VANTAGE_DIR" package/custom/luci-theme-vantage package/custom/luci-app-vantage
git clone --depth=1 https://github.com/anothaDev/luci-theme-vantage.git "$VANTAGE_DIR"
mv "$VANTAGE_DIR/luci-theme-vantage" package/custom/luci-theme-vantage
mv "$VANTAGE_DIR/luci-app-vantage" package/custom/luci-app-vantage
rm -rf "$VANTAGE_DIR"
git clone --depth=1 https://github.com/eamonxg/luci-theme-aurora.git package/custom/luci-theme-aurora
git clone --depth=1 https://github.com/eamonxg/luci-app-aurora-config.git package/custom/luci-app-aurora-config

git clone --depth=1 https://github.com/sirpdboy/luci-theme-kucat.git package/custom/luci-theme-kucat
git clone --depth=1 https://github.com/sirpdboy/luci-app-kucat-config.git package/custom/luci-app-kucat-config
