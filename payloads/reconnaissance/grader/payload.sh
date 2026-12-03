#!/bin/bash
# Title: Grader
# Description: Passive security grade of every nearby AP from its beacon (PMF, WPS, transition, TKIP)
# Author: 0x8R41NR07
# Version: 1.0
# Category: reconnaissance
#
# Listens on a monitor interface, parses each beacon's RSN / WPA / WPS / RSNX
# information elements and grades every AP in plain words (TOUGH..OPEN).
# Passive: nothing is transmitted. If Crack Triage has run, an AP you already
# have a crackable handshake for gets a HASH flag and floats to the top.
#
# Authorized use only: your own networks, or an engagement where it is in scope.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"
OUT=/root/loot/grader
TRIAGE=/root/loot/cracktriage/triage.tsv
SECS=${GRADER_SECS:-25}
mkdir -p "$OUT"

DIR=""
for d in "$(dirname "${BASH_SOURCE[0]}")" "$(dirname "$0")" "$PAYLOAD_HOME" \
         /root/payloads/user/reconnaissance/grader /mmc/root/payloads/user/reconnaissance/grader; do
    if [ -n "$d" ] && [ -x "$d/bin/grader-ui" ]; then DIR=$(cd "$d" && pwd); break; fi
done
if [ -z "$DIR" ]; then
    ERROR_DIALOG "Grader screen not found; reinstall to /root/payloads/user/reconnaissance/grader"
    exit 1
fi
UI="$DIR/bin/grader-ui"
ENGINE="$DIR/grader.sh"

tz_seconds() {
    local z; z=$(date +%z)
    local s=1; [ "${z:0:1}" = "-" ] && s=-1
    echo $(( s * (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) ))
}

# find a monitor-mode interface (or honour GRADER_IFACE)
IFACE="${GRADER_IFACE:-}"
[ -z "$IFACE" ] && IFACE=$(iw dev 2>/dev/null | awk '/Interface/ { i = $2 } /type monitor/ { print i; exit }')
if [ -z "$IFACE" ]; then
    for c in wlan1mon mon0 wlan2mon wlan1; do ip link show "$c" >/dev/null 2>&1 && { IFACE="$c"; break; }; done
fi
if [ -z "$IFACE" ]; then
    ERROR_DIALOG "No monitor interface found. Start recon / monitor mode, then open Grader."
    exit 0
fi
ip link set "$IFACE" up 2>/dev/null

LOG blue "Grader: listening on $IFACE for ${SECS}s..."
bash "$ENGINE" "$IFACE" "$OUT" "$SECS" "$TRIAGE"
n=$(grep -c . "$OUT/grades.tsv" 2>/dev/null || echo 0)
LOG green "Grader: $n APs graded"

if [ "${n:-0}" -eq 0 ]; then
    ERROR_DIALOG "No beacons heard on $IFACE. Is it in monitor mode, on a busy channel?"
    exit 0
fi

taken=0
release() { [ "$taken" = 1 ] && UI_RELEASE >/dev/null 2>&1; taken=0; }
trap 'release' EXIT
trap 'release; exit 0' INT TERM

splash="$DIR/bin/splash.raw"; [ -f "$splash" ] || splash=""
if ! UI_TAKEOVER >/dev/null 2>&1; then
    ERROR_DIALOG "Couldn't take over the screen."
    exit 1
fi
taken=1
"$UI" "$OUT/grades.tsv" "$OUT/out.txt" "$(tz_seconds)" 0 0 "$splash" 2>> "$OUT/ui.log"
release
exit 0
