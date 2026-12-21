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
grep -Fx 'TARGET_DEVICES += fiberhome_hg5585f-ct' target/linux/airoha/image/an7581.mk
sed -i -E '/^src-git video /d; /^src-git pon_drivers /s/$/^bea1486fc63c4ad4c381fb179848b64b1a64e04b/; /^src-git pon_userspace /s/$/^c5c145a5dd551d78ae6384627b3257d3809ffdff/' feeds.conf.default
./scripts/feeds update -a
./scripts/feeds install -a
for d in feeds/*; do
  if [ -d "$d/.git" ]; then echo "$d $(git -C "$d" rev-parse HEAD)" >> "$GITHUB_WORKSPACE/diag/revisions.txt"; fi
done
find package/feeds -type l -name luci-app-fwknopd -delete
stage=$(mktemp -d)
fetch anothaDev/luci-theme-vantage 94995f023d6551c921c34f977f588779fd4d7dde "$stage/vantage"
fetch VIKINGYFY/packages 3355e7d3dabc65d053669d8b1ecebee1772c052f "$stage/viking"
fetch gdy666/luci-app-lucky 6a45642e369c70d8eb4ecb7aba092e2787d42dfb "$stage/lucky"
fetch linkease/istore 29bc4bd69ba544a5443ef1b646bd3e9b285145c3 "$stage/store"
add() {
  local pkg=${1##*/}
  test -s "$1/Makefile"
  find package/feeds -type l -name "$pkg" -delete
  test ! -e "package/$pkg"
  cp -a "$1" "package/$pkg"
}
for pkg in luci-app-vantage luci-theme-vantage; do add "$stage/vantage/$pkg"; done
for pkg in gecoosac luci-app-gecoosac; do add "$stage/viking/$pkg"; done
for pkg in taskd luci-lib-taskd luci-lib-xterm luci-app-store; do add "$stage/store/luci/$pkg"; done
for pkg in lucky luci-app-lucky; do add "$stage/lucky/$pkg"; done
(cd package && bash "$GITHUB_WORKSPACE/Scripts/Honk.sh")
cp "$GITHUB_WORKSPACE/Config/AN7581-HG5585F-CT.txt" .config
mkdir -p files/etc/uci-defaults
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
failed=0
for sym in KERNEL_DEBUG_INFO_BTF KERNEL_DEBUG_FS KERNEL_CGROUP_BPF; do
  grep -Fx "CONFIG_$sym=y" .config || { echo "::error::Missing $sym"; failed=1; }
done
for pkg in kmod-airoha-xpon kmod-airoha-paged-bosa airoha-pond airoha-ponctl luci-app-pon kmod-phy-maxlinear kmod-usb3 kmod-usb-storage kmod-mt7915e kmod-mt7916-firmware airoha-en7581-mt7916-npu-firmware wpad-openssl kmod-nft-offload honk luci-app-honk dnsmasq-full luci-theme-vantage luci-app-vantage luci-app-lucky luci-app-gecoosac luci-app-microsocks luci-app-store; do
  grep -Fx "CONFIG_PACKAGE_$pkg=y" .config || { echo "::error::Missing package $pkg"; failed=1; }
done
exit "$failed"
