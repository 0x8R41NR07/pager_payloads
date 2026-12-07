#!/usr/bin/env bash
# Off-device tests for the PEEPING TOM HUNTER engine (peepingtomhunter.sh).
# Synthetic recon.db + a stubbed blue5 output. No device, no real captures.
#   tests/peeping_tom_hunter/run.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
ENGINE="$ROOT/payloads/reconnaissance/PEEPING_TOM_HUNTER/peepingtomhunter.sh"
CAM="$ROOT/payloads/reconnaissance/PEEPING_TOM_HUNTER/cameras.tsv"
F="$HERE/fixtures"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok(){ pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
no(){ fail=$((fail+1)); printf '  FAIL %s\n' "$1"; }

command -v sqlite3 >/dev/null 2>&1 || { echo "sqlite3 required for tests"; exit 2; }

# build synthetic recon.db
DB="$TMP/recon.db"
sqlite3 "$DB" < "$F/recon_cameras.sql"

row(){ awk -F'\t' -v m="$1" '$2==m{print; exit}' "$2"; }           # row by mac
field(){ awk -F'\t' -v m="$1" -v c="$2" '$2==m{print $c; exit}' "$3"; }
cnt(){ awk -F'\t' "$1" "$2" | wc -l | tr -d ' '; }
kv(){ awk -F'\t' -v k="$1" '$1==k{print $2; exit}' "$2"; }

echo "PEEPING TOM HUNTER engine tests"

# ---- scenario A: Wi-Fi only ----
OA="$TMP/a"
bash "$ENGINE" "$DB" "$OA" "$CAM" >/dev/null 2>&1
FA="$OA/cameras_found.tsv"

[ "$(cnt '$1=="wifi"' "$FA")" = 7 ] && ok "7 Wi-Fi candidates" || no "wifi count: got $(cnt '$1=="wifi"' "$FA") want 7"
[ "$(cnt '$1=="wifi" && $4=="STRONG"' "$FA")" = 5 ] && ok "5 STRONG (Wyze, Hikvision, Reolink, esp32cam, Tapo)" || no "strong count: got $(cnt '$1=="wifi" && $4=="STRONG"' "$FA") want 5"
[ "$(cnt '$1=="wifi" && $4=="MAYBE"'  "$FA")" = 2 ] && ok "2 MAYBE (IPCAM-01, TP-Link router)" || no "maybe count: got $(cnt '$1=="wifi" && $4=="MAYBE"' "$FA") want 2"
[ "$(cnt '$1=="wifi" && $4=="WEAK"'   "$FA")" = 0 ] && ok "0 WEAK (lone-low suppressed)" || no "weak count: got $(cnt '$1=="wifi" && $4=="WEAK"' "$FA") want 0"

[ "$(field ec:71:db:aa:bb:01 3 "$FA")" = "Wyze" ]     && ok "Wyze vendor"       || no "Wyze vendor: $(field ec:71:db:aa:bb:01 3 "$FA")"
[ "$(field ec:71:db:aa:bb:01 4 "$FA")" = "STRONG" ]   && ok "Wyze STRONG"       || no "Wyze conf: $(field ec:71:db:aa:bb:01 4 "$FA")"
[ "$(field 9c:b8:b5:00:00:02 3 "$FA")" = "Hikvision" ]&& ok "Hikvision by OUI"  || no "Hik vendor: $(field 9c:b8:b5:00:00:02 3 "$FA")"
[ "$(field 77:88:99:aa:bb:06 3 "$FA")" = "Reolink" ]  && ok "Reolink by SSID"   || no "Reolink vendor: $(field 77:88:99:aa:bb:06 3 "$FA")"
[ "$(field 12:34:56:78:9a:03 4 "$FA")" = "MAYBE" ]    && ok "IPCAM-01 MAYBE"    || no "IPCAM conf: $(field 12:34:56:78:9a:03 4 "$FA")"
[ "$(field 10:52:1c:00:00:07 4 "$FA")" = "STRONG" ]   && ok "esp32cam SSID STRONG" || no "esp32cam conf: $(field 10:52:1c:00:00:07 4 "$FA")"
[ "$(cnt '$2=="aa:bb:cc:dd:ee:05"' "$FA")" = 0 ]      && ok "ordinary AP not flagged" || no "CoffeeWiFi was flagged"

# ---- tightening (2026-12-07): false positives must stay gone ----
[ "$(cnt '$2=="68:02:b8:00:00:04"' "$FA")" = 0 ] && ok "ESP32 smart-light not flagged (chipset OUI removed)" || no "HomeLight flagged"
[ "$(cnt '$2=="aa:00:11:22:33:08"' "$FA")" = 0 ] && ok "'Karlo' not matched as Arlo (anchored)" || no "Karlo flagged as Arlo"
[ "$(cnt '$2=="aa:00:11:22:33:09"' "$FA")" = 0 ] && ok "'StinkerBlinker' not matched as Blink (anchored)" || no "StinkerBlinker flagged as Blink"
[ "$(cnt '$2=="b8:27:eb:00:00:11"' "$FA")" = 0 ] && ok "bare Raspberry Pi suppressed (lone low)" || no "PiHole flagged"
[ "$(field 90:72:40:00:00:10 4 "$FA")" = "MAYBE" ]  && ok "TP-Link OUI alone -> MAYBE (demoted)" || no "TP-Link router conf: $(field 90:72:40:00:00:10 4 "$FA")"
[ "$(field 90:72:40:00:00:12 4 "$FA")" = "STRONG" ] && ok "TP-Link OUI + Tapo SSID -> STRONG" || no "Tapo cam conf: $(field 90:72:40:00:00:12 4 "$FA")"

# band + channel sanity (Reolink is 5 GHz ch 36)
[ "$(field 77:88:99:aa:bb:06 6 "$FA")" = "5" ]  && ok "Reolink band 5GHz" || no "Reolink band: $(field 77:88:99:aa:bb:06 6 "$FA")"
[ "$(field 77:88:99:aa:bb:06 7 "$FA")" = "36" ] && ok "Reolink channel 36" || no "Reolink chan: $(field 77:88:99:aa:bb:06 7 "$FA")"

# summary.kv
[ "$(kv wifi "$OA/summary.kv")" = 7 ] && ok "summary wifi=7" || no "summary wifi: $(kv wifi "$OA/summary.kv")"
[ "$(kv strong "$OA/summary.kv")" = 5 ] && ok "summary strong=5" || no "summary strong: $(kv strong "$OA/summary.kv")"

# sorted: first data row is STRONG (rank 0)
[ "$(awk -F'\t' 'NR==1{print $4}' "$FA")" = "STRONG" ] && ok "sorted STRONG first" || no "first row not STRONG"

# ---- scenario B: Bluetooth enabled (stubbed blue5 output) ----
OB="$TMP/b"
LENS_BT=1 BT_SRC="cat $F/blue5_sample.txt" bash "$ENGINE" "$DB" "$OB" "$CAM" >/dev/null 2>&1
FB="$OB/cameras_found.tsv"
[ "$(cnt '$1=="bt"' "$FB")" = 2 ] && ok "2 BT cameras (Wyze Cam, Doorbell ffe0)" || no "bt count: got $(cnt '$1=="bt"' "$FB") want 2"
[ "$(field a85b4f112233 3 "$FB")" = "Wyze" ] && ok "BT Wyze name match" || no "BT Wyze vendor: $(field a85b4f112233 3 "$FB")"
[ "$(cnt '$2=="223344556677" && $4=="STRONG"' "$FB")" = 1 ] && ok "BT ffe0 UUID -> STRONG" || no "BT ffe0 not STRONG"
[ "$(cnt '$2=="112233445566"' "$FB")" = 0 ] && ok "MyPhone not flagged" || no "MyPhone flagged"
[ "$(kv total "$OB/summary.kv")" = 9 ] && ok "summary total=9 (7 wifi + 2 bt)" || no "summary total: $(kv total "$OB/summary.kv")"

# ---- scenario C: no recon.db ----
OC="$TMP/c"
bash "$ENGINE" "/nonexistent.db" "$OC" "$CAM" >/dev/null 2>&1
[ "$(kv total "$OC/summary.kv")" = 0 ] && ok "no db -> total 0, no crash" || no "no db total: $(kv total "$OC/summary.kv")"

echo
echo "peeping_tom_hunter: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
