#!/bin/bash
# Title: AP Dossier
# Description: One tap on an access point: its security grade, held handshakes, clients, crypto and sibling radios, on screen and as a self-contained HTML report.
# Author: 0x8R41NR07
# Version: 1.0
# Category: reconnaissance
#
# A recon context-menu payload: select an access point in the Pineapple Recon
# list and run this. AP Dossier captures nothing - it joins, by BSSID, what the
# firmware and the sibling payloads already know (Grader grade + crypto, Crack
# Triage handshakes, recon.db clients, sibling BSSIDs, Lure Lab, Pulse) into one
# screen, a text dossier and a static report.html.
#
# Authorized use only: your own networks, or an engagement where it is in scope.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

# BSSID of the selected AP, from the recon context menu (verified env names).
BSSID="${_RECON_SELECTED_AP_BSSID:-${_RECON_SELECTED_AP_MAC_ADDRESS:-}}"
if [ -z "$BSSID" ]; then
    ERROR_DIALOG "AP Dossier runs from an access point's context menu. Select an AP in Recon, then run it."
    exit 0
fi

# 12-hex, no separators - used for the per-AP loot folder name.
BN=$(printf '%s' "$BSSID" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
OUT="/root/loot/apdossier/$BN"
mkdir -p "$OUT"

DIR=""
for d in "$(dirname "${BASH_SOURCE[0]}")" "$(dirname "$0")" "$PAYLOAD_HOME" "$_PAYLOAD_HOME" \
         /root/payloads/recon/access_point/ap_dossier /mmc/root/payloads/recon/access_point/ap_dossier; do
    if [ -n "$d" ] && [ -x "$d/bin/apdossier-ui" ]; then DIR=$(cd "$d" && pwd); break; fi
done
if [ -z "$DIR" ]; then
    ERROR_DIALOG "AP Dossier screen not found; reinstall to /root/payloads/recon/access_point/ap_dossier"
    exit 1
fi
UI="$DIR/bin/apdossier-ui"
ENGINE="$DIR/apdossier.sh"

tz_seconds() {
    local z; z=$(date +%z)
    local s=1; [ "${z:0:1}" = "-" ] && s=-1
    echo $(( s * (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) ))
}

# Build the dossier (the engine reads the _RECON_SELECTED_AP_* env itself).
LOG blue "AP Dossier: building for $BSSID ..."
bash "$ENGINE" "$BSSID" "$OUT" >> "$OUT/engine.log" 2>&1

srcs=$(awk -F'\t' '$1=="sources"{print $2}' "$OUT/dossier.kv" 2>/dev/null)
grade=$(awk -F'\t' '$1=="grade"{print $2}' "$OUT/dossier.kv" 2>/dev/null)
LOG green "AP Dossier: ${grade:-ungraded}, sources: ${srcs:-none}. report.html in $OUT"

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
"$UI" "$OUT/dossier.kv" "$OUT/clients.tsv" "$OUT/siblings.tsv" "$(tz_seconds)" 0 0 "$splash" 2>> "$OUT/ui.log"
release
exit 0
