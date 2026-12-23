#!/bin/sh
# Mainland China defaults for unconfigured HG5585F CT radios only.
[ "$(cat /tmp/sysinfo/board_name)" = 'fiberhome,hg5585f-ct' ] || exit 0
. /lib/functions.sh
config_load wireless || exit 0
ct_radio() {
    local radio="$1" band country disabled
    config_get band "$radio" band
    [ "$band" = 5g ] || return 0
    config_get disabled "$radio" disabled
    [ "$disabled" = 1 ] || return 0
    config_get country "$radio" country
    case "$country" in ''|00|CN) ;; *) return 0 ;; esac
    uci set "wireless.$radio.country=CN"
    uci set "wireless.$radio.channel=36"
    uci set "wireless.$radio.htmode=HE160"
    uci commit wireless
}
config_foreach ct_radio wifi-device
exit 0
