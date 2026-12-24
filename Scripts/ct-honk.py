from pathlib import Path
import os, subprocess

src = Path(os.environ['GITHUB_WORKSPACE']) / 'Scripts'
base = Path('package/honk/files')

def patch(p, old, new):
    text = p.read_text()
    if text.count(old) != 1:
        raise RuntimeError(f'Unexpected patch context in {p}: {old!r}')
    p.write_text(text.replace(old, new))

def put(path, content, mode=0o755):
    p = Path('files') / path
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content)
    p.chmod(mode)
    if mode == 0o755:
        subprocess.run(['sh', '-n', p], check=True)

# Do not publish build-only feeds as remote APK repositories. Keep all build feeds enabled.
p = Path('include/feeds.mk')
s = p.read_text()
a, b = s.split('define FeedSourcesAppendAPK\n')
assert b.count('$(foreach feed,$(FEEDS_AVAILABLE),') == 1
p.write_text(a+'define FeedSourcesAppendAPK\n'+b.replace('$(foreach feed,$(FEEDS_AVAILABLE),','$(foreach feed,$(filter-out istore pon_drivers pon_userspace,$(FEEDS_AVAILABLE)),',1))
put('lib/upgrade/keep.d/honk-ct','/etc/config/honk\n/etc/honk/\n',0o644)
put('usr/libexec/honk-ct-lan',(src/'ct-honk-lan.sh').read_text())
put('etc/hotplug.d/iface/98-honk-ct', '''#!/bin/sh
(
  case "$ACTION" in ifup) ;; ifupdate) [ "$IFUPDATE_ADDRESSES" = 1 ] || exit 0 ;; *) exit 0 ;; esac
  [ "$INTERFACE" = lan ] || exit 0
  /usr/libexec/honk-ct-lan event
) </dev/null >/dev/null 2>&1 &
''')
put('etc/uci-defaults/91-honk-ct', '''#!/bin/sh
/usr/libexec/honk-ct-lan migrate || logger -t honk 'Existing profile needs review; configuration kept'
exit 0
''')
init = base/'honk.init'
patch(init, '"$HONK_CONTROL" preflight || return 1', '''/usr/libexec/honk-ct-lan prepare || return 1
\t"$HONK_CONTROL" preflight || return 1
\t/usr/libexec/honk-ct-lan record || return 1''')
# Use a bounded longer initial readiness budget; keep PID/starttime, hash, nonce,
# stability sampling and the upstream failure/rollback paths intact.
life=base/'lifecycle.sh'
patch(life,'hlp_stable=0\n\thlp_pid=','''case "$hlp_timeout" in 30) hlp_timeout=60 ;; esac
\thlp_stable=0
\thlp_pid=''')
patch(life,'echo "honk lifecycle: new managed core did not become stable and own its API listener" >&2', '''logger -t honk "Readiness timeout: attempts=$hlp_attempts stable_samples=$hlp_stable. Check procd PID, token/hash marker and LAN binding."
\techo "honk lifecycle: readiness timeout" >&2''')
# Never let a leftover small Geo file replace the verified ROM copy on upgrade.
boot=base/'90-honk-boot'
patch(boot,'if [ -s "/etc/honk/$_geo" ] && {', '''if [ ! -s "/usr/share/v2ray/$_geo" ] && [ -s "/etc/honk/$_geo" ] && {''')
patch(boot,'rm -f "/etc/honk/$_geo"','''if cmp -s "/etc/honk/$_geo" "/usr/share/v2ray/$_geo"; then
\t\t\trm -f "/etc/honk/$_geo"
\t\telse
\t\t\tlogger -t honk 'Preserving different legacy Geo file for manual review'
\t\tfi''')
# Validate before replacing shared files. Never print custom URLs.
geo=Path('package/luci-app-honk/root/usr/share/luci-app-honk/update-geo.sh')
patch(geo,'begin: $URL','begin: $TYPE')
patch(geo,'if ! fetch_with_fallback "$URL" "$TMP"; then', '''verify_download() {
        case "$URL" in https://*) ;; *) return 1 ;; esac
        curl -fsSL --proto '=https' --proto-redir '=https' --max-time 150 -o "$TMP" "$URL" 2>/dev/null || return 1
        expected=$(curl -fsSL --proto '=https' --proto-redir '=https' --max-time 30 "$URL.sha256sum" 2>/dev/null | awk 'NR==1 {print $1}')
        [ "${#expected}" = 64 ] && [ "$expected" = "$(sha256sum "$TMP" | awk '{print $1}')" ]
    }
    if ! verify_download; then''')
patch(geo,'mv -f "$TMP" "$DEST"','mv -f "$TMP" "$DEST" || { rm -f "$TMP"; exit 1; }')
for f in [init,life,boot,geo,base/'control.sh',base/'maintenance.sh',base/'preupgrade-restore.sh',Path('package/luci-app-honk/root/usr/libexec/rpcd/honk')]:
    subprocess.run(['sh','-n',f],check=True)
