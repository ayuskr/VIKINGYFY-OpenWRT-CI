#!/usr/bin/env bash
set -euo pipefail
# Run inside the independent PonWrt build tree. Never import IPQ60xx settings.
fetch() {
  local repo=$1 sha=$2 dst=$3
  git init -q "$dst"
  git -C "$dst" fetch -q --depth=1 "https://github.com/$repo.git" "$sha"
  git -C "$dst" checkout -q --detach FETCH_HEAD
  test "$(git -C "$dst" rev-parse HEAD)" = "$sha"
  echo "$repo $sha" >> "$GITHUB_WORKSPACE/diag/revisions.txt"
}
fetch pbs05/ponwrt 22ef18f93797d21144bf9d47aac69e314372ee30 .
image=target/linux/airoha/image/an7581.mk
grep -Fx 'TARGET_DEVICES += fiberhome_hg5585f-ct' "$image"
# Remove inherited disk packages only in the standard CT device definition.
sed -i '/^define Device\/fiberhome_hg5585f-ct$/,/^endef$/ { /DEVICE_PACKAGES += kmod-phy-maxlinear/a\  DEVICE_PACKAGES += $(addprefix -,$(AIROHA_USB_STORAGE_PACKAGES))
}' "$image"
grep -F 'DEVICE_PACKAGES += $(addprefix -,$(AIROHA_USB_STORAGE_PACKAGES))' "$image"
sed -i -E '/^src-git video /d; /^src-git pon_drivers /s/$/^bea1486fc63c4ad4c381fb179848b64b1a64e04b/; /^src-git pon_userspace /s/$/^c5c145a5dd551d78ae6384627b3257d3809ffdff/' feeds.conf.default
./scripts/feeds update -a
# Repair both PON packages before installing them, then refresh their local index only.
python3 "$GITHUB_WORKSPACE/Scripts/ct-pon-rust.py" 2>&1 | tee "$GITHUB_WORKSPACE/diag/pon-rust.log"
./scripts/feeds update -i pon_userspace
stage=$(mktemp -d)
fetch linkease/istore 29bc4bd69ba544a5443ef1b646bd3e9b285145c3 "$stage/store"
printf '\nsrc-link istore %s/luci\n' "$stage" >> feeds.conf.default
./scripts/feeds update istore
./scripts/feeds install -a -p istore
./scripts/feeds install -a
for d in feeds/*; do
  if [ -d "$d/.git" ]; then echo "$d $(git -C "$d" rev-parse HEAD)" >> "$GITHUB_WORKSPACE/diag/revisions.txt"; fi
done
find package/feeds -type l -name luci-app-fwknopd -delete
fetch anothaDev/luci-theme-vantage 37e855c6c9430daed39769e52a0ce8aa0eb045cb "$stage/vantage"
fetch luanmuc/luci-app-airoha-npu a4a1f20a01718f9cda99ffbba0095866ff2c7772 "$stage/luci-app-airoha-npu"
fetch gdy666/luci-app-lucky 6a45642e369c70d8eb4ecb7aba092e2787d42dfb "$stage/lucky"
add() {
  local pkg=${1##*/}
  test -s "$1/Makefile"
  find package/feeds -type l -name "$pkg" -delete
  test ! -e "package/$pkg"
  cp -a "$1" "package/$pkg"
}
for pkg in luci-app-vantage luci-theme-vantage luci-app-vantage-updater; do add "$stage/vantage/$pkg"; done
add "$stage/luci-app-airoha-npu"
for pkg in lucky luci-app-lucky; do add "$stage/lucky/$pkg"; done
(cd package && bash "$GITHUB_WORKSPACE/Scripts/Honk.sh")
cp "$GITHUB_WORKSPACE/Config/AN7581-HG5585F-CT.txt" .config
if [[ -s include/rust-package.mk ]]; then
  cat >> .config <<'EOF'

CONFIG_DEVEL=y
CONFIG_RUST_TOOLCHAINOPTS=y
CONFIG_RUST_TOOLCHAIN_PREBUILT=y
# CONFIG_KERNEL_RUST is not set
# CONFIG_BUILD_BINDGEN is not set
# CONFIG_USE_CBINDGEN is not set
# CONFIG_USE_CORROSION is not set
EOF
fi
printf '\nCONFIG_PACKAGE_airoha-pon-debug=y\nCONFIG_PACKAGE_luci-app-vantage-updater=y\nCONFIG_PACKAGE_luci-i18n-vantage-updater-zh-cn=y\n' >> .config
mkdir -p files/etc/uci-defaults
install -m 755 "$GITHUB_WORKSPACE/Scripts/ct-wifi-defaults.sh" files/etc/uci-defaults/98-ct-wifi
sh -n files/etc/uci-defaults/98-ct-wifi
bash "$GITHUB_WORKSPACE/Scripts/ct-geosite.sh"
cat > files/etc/uci-defaults/99-ponwrt-ct <<'EOF'
#!/bin/sh
[ "$(cat /tmp/sysinfo/board_name)" = 'fiberhome,hg5585f-ct' ] || exit 0
# Preserve PonWrt WAN and optical calibration. Never ship a shared WLAN key.
uci -q set luci.main.mediaurlbase='/luci-static/vantage'
uci -q commit luci
if [ -z "$(uci -q get firewall.@defaults[0].flow_offloading_hw)" ]; then
  uci set firewall.@defaults[0].flow_offloading=1
  uci set firewall.@defaults[0].flow_offloading_hw=1
  uci commit firewall
fi
exit 0
EOF
chmod 0755 files/etc/uci-defaults/99-ponwrt-ct
make defconfig 2>&1 | tee "$GITHUB_WORKSPACE/diag/defconfig.log"
cp .config "$GITHUB_WORKSPACE/diag/openwrt-config.txt"
if grep -qi 'recursive dependency detected' "$GITHUB_WORKSPACE/diag/defconfig.log"; then exit 1; fi
grep -Fx 'CONFIG_TARGET_PROFILE="DEVICE_fiberhome_hg5585f-ct"' .config
if ! grep -Fxq 'CONFIG_PACKAGE_luci-app-store=y' .config; then
  echo '::warning::iStore was not selected by defconfig. Continuing without the store.'
  grep -En -A12 '^(Package: |config PACKAGE_)(luci-app-store|taskd|luci-lib-taskd|luci-lib-xterm)$' tmp/.packageinfo tmp/.config-package.in > "$GITHUB_WORKSPACE/diag/istore-index.txt" || true
fi
failed=0
if [[ -s include/rust-package.mk ]]; then
  for sym in USE_RUST_TOOLCHAIN USE_RUST_PREBUILT; do
    grep -Fx "CONFIG_$sym=y" .config || { echo "::error::Missing $sym"; failed=1; }
  done
fi
for sym in KERNEL_DEBUG_INFO_BTF KERNEL_DEBUG_FS KERNEL_CGROUP_BPF; do
  grep -Fx "CONFIG_$sym=y" .config || { echo "::error::Missing $sym"; failed=1; }
done
for pkg in airoha-pon-debug luci-app-vantage-updater v2ray-geosite v2ray-geoip kmod-airoha-xpon kmod-airoha-paged-bosa airoha-pond airoha-ponctl luci-app-pon kmod-phy-maxlinear kmod-usb3 kmod-mt7915e kmod-mt7916-firmware airoha-en7581-mt7916-npu-firmware wpad-openssl kmod-nft-offload honk luci-app-honk dnsmasq-full luci-theme-vantage luci-app-vantage luci-app-lucky luci-app-airoha-npu luci-app-microsocks; do
  grep -Fx "CONFIG_PACKAGE_$pkg=y" .config || { echo "::error::Missing package $pkg"; failed=1; }
done
exit "$failed"
