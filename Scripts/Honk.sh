#!/usr/bin/env bash
set -euo pipefail
rev=9f5a509c1507b0d759fff9694adda00b63b93dfc
src=$(mktemp -d)
trap 'rm -rf "$src"' EXIT
git -C "$src" init -q
git -C "$src" fetch -q https://github.com/kenzok8/openwrt-honk.git refs/tags/v2026.12.24
git -C "$src" checkout -q --detach FETCH_HEAD
test "$(git -C "$src" rev-parse HEAD)" = "$rev"
for fix in 539792474ea93a72bc89c85dd1a158a901718ca3 e69203812c24c2f6713e7d72b0f8c81c62338ca8; do git -C "$src" merge-base --is-ancestor "$fix" HEAD; done
for pkg in honk luci-app-honk; do
  find feeds -type l -name "$pkg" -print -delete
  test ! -e "$pkg"
  grep -Fx 'PKG_VERSION:=2026.12.24' "$src/$pkg/Makefile"
  grep -Fx 'PKG_RELEASE:=1' "$src/$pkg/Makefile"
  cp -a "$src/$pkg" .
done
{
  echo "openwrt-honk $rev 2026.12.24-r1"
  grep -E '^(CORE_COMMIT|CORE_TAG|DOONA_COMMIT|DOONA_VERSION)=' "$src/ci/pins.env"
} | tee "$GITHUB_WORKSPACE/diag/honk-version.txt"
if [[ ${GITHUB_REF_NAME:-} == ponwrt-hg5585f-ct ]]; then
  cd ..
  python3 "$GITHUB_WORKSPACE/Scripts/ct-honk.py"
fi
