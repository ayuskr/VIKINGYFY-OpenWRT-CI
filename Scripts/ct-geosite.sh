#!/usr/bin/env bash
# Use Honk's default provider for GeoSite. Keep the feed's verified GeoIP.
set -euo pipefail
version=202612222203
url="https://github.com/Loyalsoldier/v2ray-rules-dat/releases/download/$version"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for asset in geosite.dat geosite.dat.sha256sum; do
  curl --proto '=https' --proto-redir '=https' -fLsS --retry 3 --max-time 180 "$url/$asset" -o "$work/$asset"
done
hash=$(awk 'NR==1 {print $1}' "$work/geosite.dat.sha256sum")
[[ $hash =~ ^[a-fA-F0-9]{64}$ ]]
printf '%s  %s\n' "$hash" "$work/geosite.dat" | sha256sum -c -
size=$(stat -c %s "$work/geosite.dat")
if (( size < 4194304 )) || [[ $(od -An -tx1 -N1 "$work/geosite.dat" | tr -d ' ') != 0a ]]; then
  echo "::error::GeoSite failed Honk format or size validation ($size bytes)"
  exit 1
fi
# Install through the existing package so its version, file ownership and hash match.
python3 - "$version" "$url" "$hash" <<'PY'
from pathlib import Path
import sys
version, url, digest = sys.argv[1:]
p = Path('feeds/packages/net/v2ray-geodata/Makefile')
s = p.read_text()
a = s.index('GEOSITE_VER:=')
b = s.index('endef', s.index('define Download/geosite\n', a))
p.write_text(s[:a] + f'''GEOSITE_VER:={version}
GEOSITE_FILE:=loyalsoldier-geosite-$(GEOSITE_VER).dat
define Download/geosite
  URL:={url}/
  URL_FILE:=geosite.dat
  FILE:=$(GEOSITE_FILE)
  HASH:={digest}
''' + s[b:])
PY
mkdir -p dl
cp "$work/geosite.dat" "dl/loyalsoldier-geosite-$version.dat"
printf 'GeoSite %s %s bytes SHA256 %s\n' "$version" "$size" "$hash" | tee -a "$GITHUB_WORKSPACE/diag/revisions.txt"
echo "CT_GEOSITE_HASH=$hash" >> "$GITHUB_ENV"
