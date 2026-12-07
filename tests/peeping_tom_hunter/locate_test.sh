#!/usr/bin/env bash
# Off-device tests for the PEEPING TOM HUNTER locate sampler (locate.sh).
# Exercises the RSSI-parse + locate.json/val writing via LOCATE_SRC fixtures
# (no device, no live capture, no channel lock).
#   tests/peeping_tom_hunter/locate_test.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
SAMP="$ROOT/payloads/reconnaissance/PEEPING_TOM_HUNTER/locate.sh"
F="$HERE/fixtures"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok(){ pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
no(){ fail=$((fail+1)); printf '  FAIL %s\n' "$1"; }
jget(){ sed -n 's/.*"'"$1"'":\([^,}]*\).*/\1/p' "$2"; }   # crude JSON scalar read

echo "PEEPING TOM HUNTER locate sampler tests"

# ---- Wi-Fi: strongest dBm wins (-52 over -58/-55/-70) ----
O1="$TMP/wifi"; mkdir -p "$O1"
printf 'wifi\tec:71:db:aa:bb:01\tWyze\tSTRONG\t2\t2.4\t6\t-45\tWyze_1234\tev\n' > "$O1/cameras_found.tsv"
LOCATE_SRC="cat $F/tcpdump_signal.txt" LOCATE_ONESHOT=1 bash "$SAMP" ec:71:db:aa:bb:01 "$O1" >/dev/null 2>&1
[ -f "$O1/locate.json" ] && ok "wifi locate.json written" || no "no locate.json"
[ "$(jget rssi "$O1/locate.json")" = "-52" ] && ok "wifi rssi = strongest (-52)" || no "wifi rssi = $(jget rssi "$O1/locate.json") want -52"
[ "$(jget peak "$O1/locate.json")" = "-52" ] && ok "wifi peak = -52" || no "wifi peak = $(jget peak "$O1/locate.json")"
grep -q $'\-52\t\-52\t' "$O1/locate.val" && ok "locate.val has rssi+peak" || no "locate.val bad: $(cat "$O1/locate.val")"
grep -q '"vendor":"Wyze"' "$O1/locate.json" && ok "vendor carried from sweep" || no "vendor missing"

# ---- no signal this cycle -> rssi null, no crash ----
O2="$TMP/none"; mkdir -p "$O2"
printf 'wifi\tec:71:db:aa:bb:01\tWyze\tSTRONG\t2\t2.4\t6\t-45\tWyze_1234\tev\n' > "$O2/cameras_found.tsv"
LOCATE_SRC="printf " LOCATE_ONESHOT=1 bash "$SAMP" ec:71:db:aa:bb:01 "$O2" >/dev/null 2>&1
[ "$(jget rssi "$O2/locate.json")" = "null" ] && ok "no signal -> rssi null" || no "no-signal rssi = $(jget rssi "$O2/locate.json")"

# ---- Bluetooth: read rssi for the target MAC ----
O3="$TMP/bt"; mkdir -p "$O3"
printf 'bt\ta85b4f112233\tWyze\tSTRONG\t1\tBT\t-\t-50\tWyze Cam v3\tev\n' > "$O3/cameras_found.tsv"
LOCATE_SRC="cat $F/blue5_one.txt" LOCATE_ONESHOT=1 bash "$SAMP" a85b4f112233 "$O3" >/dev/null 2>&1
[ "$(jget rssi "$O3/locate.json")" = "-47" ] && ok "bt rssi = -47" || no "bt rssi = $(jget rssi "$O3/locate.json") want -47"

# ---- separate www dir receives locate.json; loot gets locate.val ----
O4="$TMP/loot"; W4="$TMP/www"; mkdir -p "$O4" "$W4"
printf 'wifi\tec:71:db:aa:bb:01\tWyze\tSTRONG\t2\t2.4\t6\t-45\tWyze_1234\tev\n' > "$O4/cameras_found.tsv"
LOCATE_SRC="cat $F/tcpdump_signal.txt" LOCATE_ONESHOT=1 bash "$SAMP" ec:71:db:aa:bb:01 "$O4" "$W4" >/dev/null 2>&1
[ -f "$W4/locate.json" ] && ok "locate.json in www dir" || no "locate.json not in www dir"
[ -f "$O4/locate.val" ]  && ok "locate.val in loot dir" || no "locate.val not in loot dir"

echo
echo "locate sampler: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
