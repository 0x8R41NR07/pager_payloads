#!/bin/bash
# PEEPING TOM HUNTER — live radar refresher.
#
#   radar.sh <loot_dir> <www_dir>
#
# Re-reads the CURRENT signal of every detected Wi-Fi camera from recon.db every few
# seconds and writes <www_dir>/radar.json for the dashboard's live radar view. Recon keeps
# updating recon.db as it hops channels, so each camera's reading refreshes as Recon passes
# its channel (slower + jerkier than the channel-locked Locate meter — that's expected).
# recon.db is read READ-ONLY (no 26 MB copy); it tolerates reads while Recon writes.
# Transmits nothing.
#
# recon.db mac = UPPERCASE, no separators (e.g. 2A0A7959ECF8). found.tsv mac = lower:colon.
#
# radar.json: {"ts":<epoch>,"cams":[{"mac","vendor","conf","band","chan","rssi","name"},...]}
#   rssi is the live dBm (or null if the camera isn't in recon.db this moment).
#
# Test hooks: RADAR_SRC="cmd" emits 'UPPERNOCOLON<TAB>signal' lines (skips sqlite);
#             RADAR_ONESHOT=1 runs exactly one cycle (deterministic off-device tests).
#
# Authorized / own-premises use only.
set -u
export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

LOOT="${1:?usage: radar.sh <loot_dir> <www_dir>}"
WWW="${2:?usage: radar.sh <loot_dir> <www_dir>}"
RECONDB="${RECONDB:-/root/recon/recon.db}"
INT="${RADAR_INT:-7}"
FOUND="$LOOT/cameras_found.tsv"
mkdir -p "$LOOT" "$WWW"

STOP="$LOOT/radar.stop"; rm -f "$STOP"
echo "$$" > "$LOOT/radar.pid"
cleanup(){ rm -f "$STOP" "$LOOT/radar.pid"; }
trap 'cleanup' EXIT
trap 'cleanup; exit 130' INT TERM

TAB=$(printf '\t')

# live signal for a set of MACs: prints "UPPERNOCOLON<TAB>signal"
query_signals(){   # <sql-in-list>
    if [ -n "${RADAR_SRC:-}" ]; then $RADAR_SRC 2>/dev/null; return; fi
    [ -n "$1" ] || return
    sqlite3 "file:$RECONDB?mode=ro" -separator "$TAB" \
      "SELECT mac, max(signal) FROM wifi_device WHERE mac IN ($1) GROUP BY mac;" 2>/dev/null
}

write_radar(){
    local inlist sigs ts
    # IN-list of the Wi-Fi cameras' MACs in recon.db's UPPERCASE/no-separator form
    inlist=$(awk -F'\t' '$1=="wifi"{m=toupper($2); gsub(/:/,"",m); if(m!=""){printf "%s'\''%s'\''", s, m; s=","}}' "$FOUND" 2>/dev/null)
    sigs=$(query_signals "$inlist")
    ts=$(date +%s 2>/dev/null || echo 0)
    # join live signals back onto the found.tsv metadata -> radar.json
    printf '%s\n' "$sigs" | awk -F'\t' -v TS="$ts" -v FOUND="$FOUND" '
        function js(x){ gsub(/[^ -~]/," ",x); gsub(/\\/,"",x); gsub(/"/,"",x); return x }
        NR==FNR { if($1!="") sig[$1]=$2; next }           # sigs: UPPERNOCOLON \t signal
        # found.tsv: kind mac vendor conf nsig band chan signal name ev
        $1=="wifi" {
            mac=$2; up=toupper(mac); gsub(/:/,"",up)
            r=(up in sig)? sig[up] : ""
            item="{\"mac\":\"" mac "\",\"vendor\":\"" js($3) "\",\"conf\":\"" $4 \
                 "\",\"band\":\"" $6 "\",\"chan\":\"" $7 "\",\"rssi\":" (r==""?"null":r+0) \
                 ",\"name\":\"" js($9) "\"}"
            out=(n==0?item:out "," item); n++
        }
        END { printf "{\"ts\":%s,\"cams\":[%s]}\n", TS, out }
    ' - "$FOUND" > "$WWW/radar.json.tmp" 2>/dev/null
    mv "$WWW/radar.json.tmp" "$WWW/radar.json" 2>/dev/null
}

while :; do
    [ -f "$FOUND" ] && write_radar
    [ "${RADAR_ONESHOT:-0}" = 1 ] && break
    [ -f "$STOP" ] && break
    sleep "$INT"
done
exit 0
