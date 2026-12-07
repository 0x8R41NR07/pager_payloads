#!/bin/bash
# PEEPING TOM HUNTER — RSSI locate sampler.
#
#   locate.sh <mac> <loot_dir> [www_dir]
#
# Locks onto one detected camera and samples its signal strength ~1x/second so
# you can walk toward it. For Wi-Fi it channel-locks Recon to the target's channel
# (PINEAPPLE_EXAMINE_CHANNEL — wlan1mon is otherwise swept across all bands, the
# #1 reason a naive capture reads nothing) and reads the radiotap signal from
# tcpdump -e; for Bluetooth it polls blue5ctl. Transmits nothing.
#
# Writes every cycle:
#   <www_dir>/locate.json   {"mac","vendor","name","rssi","peak","ts"}  (web UI)
#   <loot_dir>/locate.val   "rssi<TAB>peak<TAB>mac"                     (panel screen)
# Stops when <loot_dir>/locate.stop exists, or after LOCATE_MAX seconds (0=forever).
#
# Test hook: LOCATE_SRC = a command emitting tcpdump -e lines (skips live capture);
# with LOCATE_ONESHOT=1 it runs exactly one cycle and exits (for off-device tests).
#
# Authorized / own-premises use only.
set -u
export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

MAC_RAW="${1:?usage: locate.sh <mac> <loot_dir> [www_dir]}"
LOOT="${2:?usage: locate.sh <mac> <loot_dir> [www_dir]}"
WWW="${3:-$LOOT}"
IFACE="${PTH_IFACE:-wlan1mon}"
BURST="${LOCATE_BURST:-1}"           # seconds of capture per sample
LOCATE_MAX="${LOCATE_MAX:-0}"
mkdir -p "$LOOT" "$WWW"

MAC=$(printf '%s' "$MAC_RAW" | tr 'A-F' 'a-f' | tr -cd '0-9a-f:')
MACNC=$(printf '%s' "$MAC" | tr -d ':')
STOP="$LOOT/locate.stop"; rm -f "$STOP"
echo "$$" > "$LOOT/locate.pid"

# ---- target facts from the last sweep (vendor/name/kind/band/channel) ----
KIND=wifi; VENDOR=""; NAME=""; CHAN=""; BAND=""
FOUND="$LOOT/cameras_found.tsv"
if [ -f "$FOUND" ]; then
    row=$(awk -F'\t' -v m="$MAC" 'tolower($2)==m{print; exit}' "$FOUND")
    if [ -n "$row" ]; then
        KIND=$(printf '%s' "$row" | cut -f1)
        VENDOR=$(printf '%s' "$row" | cut -f3)
        BAND=$(printf '%s' "$row" | cut -f6)
        CHAN=$(printf '%s' "$row" | cut -f7)
        NAME=$(printf '%s' "$row" | cut -f9)
    fi
fi
# sanitise for JSON (drop quotes/backslashes/controls)
jsan(){ printf '%s' "$1" | tr -d '"\\' | tr -c '[:print:]' ' ' | sed 's/  */ /g; s/^ //; s/ $//'; }
VENDOR_J=$(jsan "$VENDOR"); NAME_J=$(jsan "$NAME")

# ---- channel lock (Wi-Fi only; restore hopping on exit) ----
LOCKED=0
unlock(){ [ "$LOCKED" = 1 ] || return 0; PINEAPPLE_EXAMINE_RESET >/dev/null 2>&1; PINEAPPLE_HOPPING_START >/dev/null 2>&1; LOCKED=0; }
cleanup(){ unlock; rm -f "$STOP" "$LOOT/locate.pid"; }
trap 'cleanup' EXIT
trap 'cleanup; exit 130' INT TERM

if [ "$KIND" = wifi ] && [ -n "$CHAN" ] && [ "$CHAN" != "?" ] && [ -z "${LOCATE_SRC:-}" ]; then
    if command -v PINEAPPLE_EXAMINE_CHANNEL >/dev/null 2>&1 && PINEAPPLE_EXAMINE_CHANNEL "$CHAN" >/dev/null 2>&1; then
        LOCKED=1
    elif command -v iw >/dev/null 2>&1; then
        iw dev "$IFACE" set channel "$CHAN" >/dev/null 2>&1
    fi
fi

# ---- parse the strongest dBm from a batch of tcpdump -e lines (stdin) ----
# radiotap prints e.g. "-58dBm signal"; pick the max (closest to 0) seen.
parse_rssi(){
    awk '{
        for(i=1;i<=NF;i++){
            if($i ~ /^-?[0-9]+dBm$/){
                v=$i; sub(/dBm$/,"",v); v+=0
                if(v>=-120 && v<=0){ if(!seen||v>mx){mx=v; seen=1} }
            }
        }
    } END{ if(seen) print mx }'
}

sample_wifi(){
    if [ -n "${LOCATE_SRC:-}" ]; then $LOCATE_SRC 2>/dev/null | parse_rssi
    else timeout "$BURST" tcpdump -i "$IFACE" -e -nn "ether host $MAC" 2>/dev/null | parse_rssi; fi
}
sample_bt(){
    if [ -n "${LOCATE_SRC:-}" ]; then src="$($LOCATE_SRC 2>/dev/null)"
    else src="$(timeout 4 blue5ctl fetch -n 100 -s rssi 2>/dev/null)"; fi
    printf '%s\n' "$src" | awk -v m="$MACNC" '
        { line=tolower($0); g=line; gsub(/[:-]/,"",g)
          if(index(g,m)){ for(i=1;i<=NF;i++){ v=$i; if(v ~ /^-?[0-9]+$/ && v+0<=0 && v+0>=-120){print v; exit} } } }'
}

write_out(){ # <rssi>
    local r="$1" ts; ts=$(date +%s 2>/dev/null)
    if [ -n "$r" ]; then
        [ -z "$PEAK" ] && PEAK="$r"
        [ "$r" -gt "$PEAK" ] 2>/dev/null && PEAK="$r"
        printf '{"mac":"%s","vendor":"%s","name":"%s","rssi":%s,"peak":%s,"ts":%s}\n' \
            "$MAC" "$VENDOR_J" "$NAME_J" "$r" "$PEAK" "${ts:-0}" > "$WWW/locate.json.tmp"
        printf '%s\t%s\t%s\n' "$r" "$PEAK" "$MAC" > "$LOOT/locate.val"
    else
        printf '{"mac":"%s","vendor":"%s","name":"%s","rssi":null,"peak":%s,"ts":%s}\n' \
            "$MAC" "$VENDOR_J" "$NAME_J" "${PEAK:-null}" "${ts:-0}" > "$WWW/locate.json.tmp"
        printf '\t%s\t%s\n' "${PEAK:-}" "$MAC" > "$LOOT/locate.val"
    fi
    mv "$WWW/locate.json.tmp" "$WWW/locate.json" 2>/dev/null
}

PEAK=""; START=$(date +%s 2>/dev/null || echo 0)
while :; do
    if [ "$KIND" = bt ]; then r=$(sample_bt); else r=$(sample_wifi); fi
    write_out "$r"
    [ "${LOCATE_ONESHOT:-0}" = 1 ] && break
    [ -f "$STOP" ] && break
    if [ "$LOCATE_MAX" -gt 0 ]; then
        now=$(date +%s 2>/dev/null || echo 0)
        [ $(( now - START )) -ge "$LOCATE_MAX" ] && break
    fi
    [ -n "${LOCATE_SRC:-}" ] || [ "$KIND" = bt ] && sleep 1
done
exit 0
