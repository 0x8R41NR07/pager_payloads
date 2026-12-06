#!/bin/bash
# Title: Client Profile
# Description: One tap on a client: a short passive capture of its probe/association frames, fingerprinted into a device class and OS guess from the capabilities it advertises (not just its OUI). Matches your own labelled devices; unknown stays unknown.
# Author: 0x8R41NR07
# Version: 1.0
# Category: reconnaissance
#
# A recon *client* context-menu payload: select a client (station) in the
# Pineapple Recon list and run this. The capability IEs it needs are not stored
# anywhere on the device, so Client Profile listens briefly (monitor mode,
# filtered to the client's MAC) for the client's own probe / association
# requests, walks their tagged IEs (HT/VHT/HE caps, extended caps, supported
# rates, vendor OUIs), and turns that into a fingerprint.
#
# It does NOT profile where the owner lives or works from probed SSIDs - that is
# deliberately out of scope (no individual tracking).
#
# Authorized use only: your own devices, or an engagement where it is in scope.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

# Selected client's MAC, from the recon context menu (verified env names).
MAC="${_RECON_SELECTED_CLIENT_MAC_ADDRESS:-${_RECON_SELECTED_CLIENT_MAC:-}}"
if [ -z "$MAC" ]; then
    ERROR_DIALOG "Client Profile runs from a client's context menu. Select a client (station) in Recon, then run it."
    exit 0
fi

# 12-hex lowercase, no separators - used for the per-client loot folder name.
MN=$(printf '%s' "$MAC" | tr 'A-F' 'a-f' | tr -cd '0-9a-f')
OUT="/root/loot/clientprofile/$MN"
mkdir -p "$OUT"

DIR=""
for d in "$(dirname "${BASH_SOURCE[0]}")" "$(dirname "$0")" "$PAYLOAD_HOME" "$_PAYLOAD_HOME" \
         /root/payloads/recon/client/client_profile /mmc/root/payloads/recon/client/client_profile; do
    if [ -n "$d" ] && [ -x "$d/bin/clientprofile-ui" ]; then DIR=$(cd "$d" && pwd); break; fi
done
if [ -z "$DIR" ]; then
    ERROR_DIALOG "Client Profile screen not found; reinstall to /root/payloads/recon/client/client_profile"
    exit 1
fi
UI="$DIR/bin/clientprofile-ui"
ENGINE="$DIR/clientprofile.sh"

tz_seconds() {
    local z; z=$(date +%z)
    local s=1; [ "${z:0:1}" = "-" ] && s=-1
    echo $(( s * (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) ))
}

# Label tables: the shipped seed plus whatever learn mode has appended.
export CP_LABELS="$DIR/labels.tsv"
export CP_LEARNED="/root/loot/clientprofile/learned.tsv"
# Active nudge chosen at build time: passive first, deauth-nudge only if the
# passive window captured nothing and the client's current BSSID is known.
export CP_NUDGE="${CP_NUDGE:-1}"
export CP_BT="${CP_BT:-1}"

LOG blue "Client Profile: listening for $MAC ..."
bash "$ENGINE" "$MAC" "$OUT" >> "$OUT/engine.log" 2>&1

label=$(awk -F'\t' '$1=="label"{print $2; exit}' "$OUT/profile.kv" 2>/dev/null)
klass=$(awk -F'\t' '$1=="class"{print $2; exit}' "$OUT/profile.kv" 2>/dev/null)
cap=$(awk -F'\t' '$1=="captured"{print $2; exit}' "$OUT/profile.kv" 2>/dev/null)
if [ "${cap:-0}" = 1 ]; then
    LOG green "Client Profile: ${label:-unknown} (${klass:-unknown}). report.html in $OUT"
else
    LOG yellow "Client Profile: no probe/assoc frames captured - device idle? Retry when it is active."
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
"$UI" "$OUT/profile.kv" "$OUT/evidence.tsv" "$(tz_seconds)" 0 0 "$splash" 2>> "$OUT/ui.log"
release
exit 0
