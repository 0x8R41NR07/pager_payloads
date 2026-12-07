#!/bin/bash
# Off-device tests for PEEPING TOM HUNTER resilience.sh.
# No hardware, no transmitting: RESIL_DRY=1 + RESIL_SRC + RESIL_ONESHOT drive
# the orchestration deterministically. Verifies AP resolution from recon.db,
# the Bluetooth refusal, the second-bound clamp, and the result kv.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
RESIL="$HERE/../../payloads/reconnaissance/PEEPING_TOM_HUNTER/resilience.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok()   { pass=$((pass+1)); }
bad()  { fail=$((fail+1)); echo "  FAIL: $1"; }
chk()  { if [ "$2" = "$3" ]; then ok; else bad "$1 (want '$3', got '$2')"; fi; }
has()  { if printf '%s' "$2" | grep -qi -- "$3"; then ok; else bad "$1 (missing '$3')"; fi; }
kv()   { awk -F'\t' -v k="$2" '$1==k{print $2; exit}' "$1"; }

CAM="ec:71:db:aa:bb:01"
AP="a4:cf:12:34:56:78"

# ---- synthetic recon.db: camera (sta) handshook with its AP ---------------
DB="$WORK/recon.db"
if command -v sqlite3 >/dev/null 2>&1; then
sqlite3 "$DB" <<SQL
CREATE TABLE wifi_device(hash TEXT, mac TEXT, signal INT, freq INT, packets INT);
CREATE TABLE handshake(stahash TEXT, aphash TEXT, time INT);
INSERT INTO wifi_device VALUES('stah1','$CAM',-50,2437,10);
INSERT INTO wifi_device VALUES('aph1','$AP',-40,2437,99);
INSERT INTO handshake VALUES('stah1','aph1',1000);
SQL
else
  echo "sqlite3 missing - cannot run resilience tests"; exit 1
fi

mkfound() {   # <dir> <kind>  -- one camera row of the given kind
    local d="$1" k="$2"
    printf '%s\t%s\tReolink\tSTRONG\t1\t2.4\t6\t-50\t\toui~Reolink(high)\n' "$k" "$CAM" > "$d/cameras_found.tsv"
}

# ===========================================================================
echo "# 1. DRY run, camera heard the whole time -> resolves AP, 'shrugged off'"
L1="$WORK/l1"; mkdir -p "$L1"; mkfound "$L1" wifi
RECONDB="$DB" RESIL_DRY=1 RESIL_ONESHOT=1 RESIL_SRC="printf -- -55dBm\t$CAM\n" \
    bash "$RESIL" "$CAM" "$L1" 10 >/dev/null 2>&1
K="$L1/resilience.kv"
chk "target"         "$(kv "$K" target)"        "$CAM"
chk "vendor"         "$(kv "$K" vendor)"        "Reolink"
chk "ap resolved"    "$(kv "$K" ap)"            "$AP"
chk "channel"        "$(kv "$K" channel)"       "6"
chk "secs"           "$(kv "$K" secs)"          "10"
chk "mode DRY"       "$(kv "$K" mode)"          "DRY"
chk "present_before" "$(kv "$K" present_before)" "1"
chk "dropped=no"     "$(kv "$K" dropped)"       "no"
chk "recovered=yes"  "$(kv "$K" recovered)"     "yes"
chk "sent>=1"        "$([ "$(kv "$K" sent)" -ge 1 ] && echo y)" "y"

echo "# 2. DRY run, camera NOT heard -> baseline unknown, no recovery"
L2="$WORK/l2"; mkdir -p "$L2"; mkfound "$L2" wifi
RECONDB="$DB" RESIL_DRY=1 RESIL_ONESHOT=1 RESIL_SRC="printf nothing-here\n" \
    bash "$RESIL" "$CAM" "$L2" 10 >/dev/null 2>&1
K2="$L2/resilience.kv"
chk "dropped=unknown" "$(kv "$K2" dropped)"    "unknown"
chk "present_before0" "$(kv "$K2" present_before)" "0"
chk "recovered=no"    "$(kv "$K2" recovered)"  "no"

echo "# 3. Bluetooth target is refused (deauth is Wi-Fi only)"
L3="$WORK/l3"; mkdir -p "$L3"; mkfound "$L3" bt
out3=$(RECONDB="$DB" RESIL_DRY=1 bash "$RESIL" "$CAM" "$L3" 10 2>&1)
K3="$L3/resilience.kv"
chk "mode n/a"   "$(kv "$K3" mode)" "n/a"
has "bt note"    "$(kv "$K3" note)" "Bluetooth"
has "bt stdout"  "$out3"            "Bluetooth"

echo "# 4. second-bound clamp (999 -> 30, junk -> 10)"
L4="$WORK/l4"; mkdir -p "$L4"; mkfound "$L4" wifi
RECONDB="$DB" RESIL_DRY=1 RESIL_ONESHOT=1 RESIL_SRC="printf -- -55dBm\t$CAM\n" \
    bash "$RESIL" "$CAM" "$L4" 999 >/dev/null 2>&1
chk "clamp hi 30" "$(kv "$L4/resilience.kv" secs)" "30"
L5="$WORK/l5"; mkdir -p "$L5"; mkfound "$L5" wifi
RECONDB="$DB" RESIL_DRY=1 RESIL_ONESHOT=1 RESIL_SRC="printf -- -55dBm\t$CAM\n" \
    bash "$RESIL" "$CAM" "$L5" abc >/dev/null 2>&1
chk "junk -> 10" "$(kv "$L5/resilience.kv" secs)" "10"

echo "# 5. LIVE mode with no AP on record -> refuses to target, no transmit"
L6="$WORK/l6"; mkdir -p "$L6"
printf 'wifi\t99:99:99:99:99:99\tWyze\tMAYBE\t1\t2.4\t6\t-60\t\toui~Wyze(med)\n' > "$L6/cameras_found.tsv"
out6=$(RECONDB="$DB" bash "$RESIL" "99:99:99:99:99:99" "$L6" 10 2>&1)
has "no-AP note"   "$(kv "$L6/resilience.kv" note)" "access point"
has "no-AP stdout" "$out6" "can't target"

echo
echo "resilience: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
