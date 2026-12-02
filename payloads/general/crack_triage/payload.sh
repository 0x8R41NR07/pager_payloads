#!/bin/bash
# Title: Crack Triage
# Description: Rank captured handshakes by how likely they are to crack; best-first list + best.22000
# Author: 0x8R41NR07
# Version: 0.1
# Category: general
#
# Reads the handshakes the firmware already captured (/root/loot/handshakes),
# scores each network (PMKID / full 4-way / challenge-only, plus an SSID-family
# guess at the default-key strength) and shows a best-first list. Writes
# /root/loot/cracktriage/best.22000 (one best hash per crackable network, in
# rank order) for hashcat -m 22000. Read-only: it never cracks or uploads.
#
# Authorized use only: your own networks, or an engagement where it is in scope.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"
HS_DIR=/root/loot/handshakes
OUT=/root/loot/cracktriage
mkdir -p "$OUT"

DIR=""
for d in "$(dirname "${BASH_SOURCE[0]}")" "$(dirname "$0")" "$PAYLOAD_HOME" \
         /root/payloads/user/general/crack_triage /mmc/root/payloads/user/general/crack_triage; do
    if [ -n "$d" ] && [ -x "$d/bin/cracktriage-ui" ]; then DIR=$(cd "$d" && pwd); break; fi
done
if [ -z "$DIR" ]; then
    ERROR_DIALOG "Crack Triage screen not found; reinstall to /root/payloads/user/general/crack_triage"
    exit 1
fi
UI="$DIR/bin/cracktriage-ui"
ENGINE="$DIR/cracktriage.sh"
FAM="$DIR/families.tsv"

tz_seconds() {
    local z; z=$(date +%z)
    local s=1; [ "${z:0:1}" = "-" ] && s=-1
    echo $(( s * (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) ))
}

if [ ! -d "$HS_DIR" ] || [ -z "$(find "$HS_DIR" -type f \( -name '*.22000' -o -name '*.pcap' -o -name '*.pcapng' \) 2>/dev/null | head -n 1)" ]; then
    ERROR_DIALOG "No handshakes yet. Capture some, then open Crack Triage."
    exit 0
fi

LOG blue "Crack Triage: scoring captured handshakes..."
bash "$ENGINE" "$HS_DIR" "$OUT" "$FAM"
n=$(grep -c . "$OUT/triage.tsv" 2>/dev/null || echo 0)
LOG green "Crack Triage: $n networks, best.22000 in $OUT"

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
"$UI" "$OUT/triage.tsv" "$OUT/out.txt" "$(tz_seconds)" 0 0 "$splash" 2>> "$OUT/ui.log"
release
exit 0
