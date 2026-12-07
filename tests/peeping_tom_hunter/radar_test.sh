#!/bin/bash
# Off-device tests for PEEPING TOM HUNTER radar.sh (live overview refresher).
# No hardware: RADAR_SRC feeds synthetic "UPPERNOCOLON<TAB>signal" rows and
# RADAR_ONESHOT=1 runs one cycle. Verifies the radar.json join, Wi-Fi-only scope,
# MAC normalisation, and the null-when-absent case.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
RADAR="$HERE/../../payloads/reconnaissance/PEEPING_TOM_HUNTER/radar.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass+1)); }
bad(){ fail=$((fail+1)); echo "  FAIL: $1"; }
has(){ if grep -q -- "$2" "$1"; then ok; else bad "$3"; fi; }
hasnt(){ if grep -q -- "$2" "$1"; then bad "$3"; else ok; fi; }

# found.tsv: wifi Reolink + wifi Ring + a BT cam (must be excluded from radar)
FT="$WORK/cameras_found.tsv"
{
  printf 'wifi\tec:71:db:aa:bb:01\tReolink\tSTRONG\t2\t5\t36\t-52\tREOLINK-X\toui~Reolink\n'
  printf 'wifi\t64:a2:f9:00:00:02\tRing\tSTRONG\t1\t2.4\t6\t-71\t\toui~Ring\n'
  printf 'wifi\t90:72:40:00:00:03\tTP-Link\tMAYBE\t1\t2.4\t11\t-80\tFritzRepeater\toui~TP-Link\n'
  printf 'bt\ta85b4f112233\tWyze\tSTRONG\t1\tBT\t-\t-50\tWyze Cam\tbtname~wyze\n'
} > "$FT"

# live signals: Reolink stronger now (-44), Ring same (-71); TP-Link NOT reported (absent)
SRC='printf EC71DBAABB01\t-44\n64A2F9000002\t-71\n'

echo "# 1. radar.json builds with live signals joined by MAC"
RADAR_ONESHOT=1 RADAR_SRC="$SRC" bash "$RADAR" "$WORK" "$WORK" >/dev/null 2>&1
J="$WORK/radar.json"
[ -f "$J" ] && ok || bad "radar.json not written"
has "$J" '"ts":'                 "no ts field"
has "$J" '"mac":"ec:71:db:aa:bb:01"' "Reolink mac missing"
has "$J" '"rssi":-44'            "Reolink live rssi (-44) not applied"
has "$J" '"rssi":-71'            "Ring live rssi (-71) missing"
has "$J" '"vendor":"Reolink"'    "vendor not carried through"
has "$J" '"conf":"STRONG"'       "confidence not carried through"

echo "# 2. Bluetooth camera is excluded (radar is Wi-Fi / recon.db only)"
hasnt "$J" 'a85b4f112233'        "BT cam leaked into radar.json"
hasnt "$J" 'Wyze'                "BT vendor leaked into radar.json"

echo "# 3. a camera with no live signal -> rssi null (still shown)"
has "$J" '"mac":"90:72:40:00:00:03"' "TP-Link cam dropped (should stay, null rssi)"
has "$J" '"rssi":null'           "absent camera should be rssi:null"

echo "# 4. stale lock files cleaned up"
[ ! -f "$WORK/radar.pid" ] && ok || bad "radar.pid left behind"

echo
echo "radar: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
