#!/bin/sh
# Store the managed listener only. Never log configuration or credentials.
umask 077
mode=$1
. /lib/functions.sh
. /lib/functions/network.sh
. /usr/share/honk/lifecycle.sh || exit 1
cfg=/etc/honk/config.dae
stamp=/etc/honk/.ct-lan-endpoint
db=/etc/honk/state/honk.db
pending=/var/run/honk-ct-deferred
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
if [ "$mode" = event ]; then
    mkdir /var/run/honk-ct-event.lock 2>/dev/null || exit 0
    trap 'rmdir /var/run/honk-ct-event.lock' EXIT
    sleep 3
fi
[ "$(uci -q get honk.main.enabled)" = 1 ] || exit 0
[ "$(uci -q get honk.main.lan_network || echo lan)" = lan ] || exit 0
[ "$(uci -q get honk.main.system_managed)" = 1 ] || exit 0
follow=$(uci -q get honk.main.ct_follow_lan)
[ "$follow" != 0 ] || exit 0
case "$(config_owner "$cfg")" in file) target=$cfg ;; system) target=/etc/honk/system.dae ;; *) exit 0 ;; esac
[ -f "$target" ] && [ ! -L "$target" ] || exit 1
port=$(uci -q get honk.main.listen_port || echo 9527)
case "$port" in ''|*[!0-9]*) exit 1 ;; esac
[ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || exit 1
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
    n=$((n+1))
    if [ "$n" -ge 15 ]; then
        [ "$mode" != prepare ] || touch "$pending"
        logger -t honk 'LAN address not ready; waiting for LAN ifup'
        exit 1
    fi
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
    [ "$(uci -q get honk.main.enabled)" = 1 ] || exit 0
    [ "$(endpoint "$target")" = "$old" ] || exit 0
    if [ -n "$(honk_lifecycle_managed_pid)" ]; then
        [ "$old" != "$new" ] && [ "$last" = "$old" ] || exit 0
        /etc/init.d/honk restart || logger -t honk 'LAN change restart failed; check Honk status'
    elif [ -z "$(pidof honk-core)" ] && [ -z "$(honk_lifecycle_procd_pid)" ]; then
        [ -f "$pending" ] || exit 0
        rm -f "$pending"
        /etc/init.d/honk start || logger -t honk 'Deferred start failed'
    fi
    exit 0
fi
[ "$mode" = prepare ] || exit 1
rm -f "$pending"
[ "$old" != "$new" ] || exit 0
# Without a recorded endpoint only adopt the generated LAN template or an explicit opt-in.
if [ -z "$last" ] && [ "$follow" != 1 ]; then
    [ "$(uci -q get honk.main.initialized)" = 1 ] || exit 0
    grep -Eq '^[[:space:]]*lan_interface:[[:space:]]*br-lan[[:space:]]*$' "$target" || exit 0
    awk -v ip="${old%:*}" '/# honk:local-direct-begin/{b=1;next} /# honk:local-direct-end/{b=0} b && /^[[:space:]]*dip\(/ {sub(/^[^(]*\(/,"");sub(/\).*/,"");gsub(/[[:space:]\047\"]/,""); n=split($0,x,",");for(i=1;i<=n;i++)if(x[i]==ip || x[i]==ip "/32")ok=1} END{exit !ok}' "$cfg" || exit 0
fi
if [ -z "$last" ] && [ "$follow" != 1 ]; then
    ip -4 -o addr show | awk -v a="${old%:*}" '{split($4,x,"/"); if(x[1]==a)ok=1} END{exit !ok}' && exit 0
fi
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
