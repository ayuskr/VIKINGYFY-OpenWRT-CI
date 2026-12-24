#!/bin/sh
# Keep only a managed endpoint, never the contents of a user's profile, in the tracking file.
umask 077
. /lib/functions.sh
. /lib/functions/network.sh
. /usr/share/honk/lifecycle.sh || exit 1
cfg=/etc/honk/config.dae
stamp=/etc/honk/.ct-lan-endpoint
db=/etc/honk/state/honk.db
mode=$1
[ -s "$cfg" ] && [ ! -L "$cfg" ] || exit 1
if [ "$mode" = migrate ]; then
    [ "$(uci -q get honk.main.initialized)" != 1 ] || exit 0
    [ -s "$db" ] && [ ! -L "$db" ] || exit 0
    [ "$(sqlite3 -readonly "$db" 'PRAGMA quick_check;' 2>/dev/null)" = ok ] || exit 1
    [ "$(sqlite3 -readonly "$db" "SELECT count(*) FROM sqlite_master WHERE type='table';" 2>/dev/null)" -gt 0 ] || exit 1
    DAE_LOCATION_ASSET=/usr/share/v2ray /usr/bin/honk-core config validate --config "$cfg" >/dev/null 2>&1 || exit 1
    uci -q set honk.main.initialized=1 && uci -q commit honk || exit 1
    exit 0
fi
[ "$(uci -q get honk.main.enabled)" = 1 ] || exit 0
[ "$(uci -q get honk.main.lan_network || echo lan)" = lan ] || exit 0
[ "$(uci -q get honk.main.system_managed)" = 1 ] || exit 0
[ "$(uci -q get honk.main.ct_follow_lan)" != 0 ] || exit 0
case "$(config_owner "$cfg")" in file) target=$cfg ;; system) target=/etc/honk/system.dae ;; *) exit 0 ;; esac
[ -f "$target" ] && [ ! -L "$target" ] || exit 1
port=$(uci -q get honk.main.listen_port || echo 9527)
case "$port" in ''|*[!0-9]*) exit 1 ;; esac
[ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || exit 1
# Only recognize the generated native_api block with authentication enabled.
endpoint() {
    awk '/^[ \t]*native_api[ \t]*\{[ \t]*$/ {inside=1; blocks++; next}
         inside && /^[ \t]*}/ {inside=0}
         inside && /^[ \t]*password_auth:[ \t]*true[ \t]*$/ {auth++}
         inside && /^[ \t]*listen:/ {n++; addr=$2; gsub(/\047/,"",addr)}
         END {if(blocks==1 && n==1 && auth==1 && addr~/^[0-9.]+:[0-9]+$/)print addr}' "$1"
}
old=$(endpoint "$target")
[ -n "$old" ] && [ "${old##*:}" = "$port" ] || exit 0
last=$(cat "$stamp" 2>/dev/null)
if [ -n "$last" ] && [ "$last" != "$old" ]; then exit 0; fi
n=0
while :; do
    network_flush_cache 2>/dev/null || :
    addr=; dev=
    if network_get_ipaddr addr lan && network_get_device dev lan && [ -n "$addr" ] && [ -n "$dev" ]; then
        case "$addr" in 0.*|127.*|*[!0-9.]*) exit 1 ;; esac
        if ip -4 -o addr show dev "$dev" | awk -v a="$addr" '{split($4,x,"/"); if(x[1]==a)ok=1} END{exit !ok}'; then break; fi
    fi
    n=$((n+1)); [ "$n" -lt 15 ] || { logger -t honk 'LAN address not ready; deferring start'; exit 1; }
    sleep 1
done
new=$addr:$port
if [ "$mode" = record ]; then
    [ "$old" = "$new" ] || exit 0
    [ "$last" != "$old" ] || exit 0
    printf '%s\n' "$new" > "$stamp.tmp.$$" && mv -f "$stamp.tmp.$$" "$stamp"
    exit $?
fi
if [ "$mode" = event ]; then
    mkdir /var/run/honk-ct-event.lock 2>/dev/null || exit 0
    trap 'rmdir /var/run/honk-ct-event.lock' EXIT
    sleep 3
    [ "$(uci -q get honk.main.enabled)" = 1 ] || exit 0
    [ "$(endpoint "$target")" = "$old" ] || exit 0
    if [ -n "$(honk_lifecycle_managed_pid)" ]; then
        [ "$old" != "$new" ] && [ "$last" = "$old" ] || exit 0
        /etc/init.d/honk restart || logger -t honk 'LAN change restart failed; check Honk status'
    elif [ -z "$(pidof honk-core)" ] && [ -z "$(honk_lifecycle_procd_pid)" ]; then
        [ -f /var/run/honk-ct-deferred ] || exit 0
        rm -f /var/run/honk-ct-deferred
        /etc/init.d/honk start || logger -t honk 'Deferred start failed'
    fi
    exit 0
fi
[ "$mode" = prepare ] || exit 1
rm -f /var/run/honk-ct-deferred
[ "$old" != "$new" ] || exit 0
# On first upgrade require either the recorded endpoint or matching generated local-direct evidence.
if [ -z "$last" ]; then
    [ "$(uci -q get honk.main.initialized)" = 1 ] || exit 0
    [ "$(uci -q get honk.main.ct_follow_lan)" = 1 ] || awk -v ip="${old%:*}" '/# honk:local-direct-begin/{b=1;next} /# honk:local-direct-end/{b=0} b && index($0,"dip(" ip ")") {ok=1} END{exit !ok}' "$cfg" || exit 0
fi
ip -4 -o addr show | awk -v a="${old%:*}" '{split($4,x,"/"); if(x[1]==a)ok=1} END{exit !ok}' && exit 0
work=$(mktemp -d /etc/honk/.lan.XXXXXX) || exit 1
trap 'rm -rf "$work"' EXIT
cp -p "$target" "$work/original" || exit 1
awk -v old="$old" -v new="$new" '
  /^[ \t]*native_api[ \t]*\{[ \t]*$/ {inside=1}
  inside && /^[ \t]*}/ {inside=0}
  inside && /^[ \t]*listen:/ && $2=="\047" old "\047" {p=index($0,$2); $0=substr($0,1,p-1) "\047" new "\047" substr($0,p+length($2)); n++}
  {print} END {if(n!=1)exit 1}' "$work/original" > "$work/updated" || exit 1
cmp -s "$target" "$work/original" || exit 1
mv "$work/updated" "$target" || exit 1
if ! DAE_LOCATION_ASSET=/usr/share/v2ray /usr/bin/honk-core config validate --config "$cfg" >/dev/null 2>&1; then
    mv "$work/original" "$target"; logger -t honk 'LAN listener validation failed; restored configuration'; exit 1
fi
printf '%s\n' "$new" > "$stamp.tmp.$$" && mv -f "$stamp.tmp.$$" "$stamp"
