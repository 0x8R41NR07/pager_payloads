#!/bin/bash
# Grader engine against synthetic beacon frames (no radio). Builds known IEs
# with gen.py, grades them, and checks the words, fields and the Crack Triage
# HASH join.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
GR="$ROOT/payloads/reconnaissance/grader/grader.sh"
python3 "$HERE/gen.py" > "$W/frames.hex"
: > "$W/none"
T="$W/out/grades.tsv"
run() { GRADER_FRAMES="$W/frames.hex" GRADER_TRIAGE="$1" bash "$GR" x "$W/out" 0 x >/dev/null 2>&1; }
fail() { echo "grader: FAIL $*"; echo "--- grades.tsv"; cat "$T" 2>/dev/null; exit 1; }
g() { awk -F'\t' -v e="$2" '$4 == e { print $'"$1"'; exit }' "$T"; }   # col N for essid e
pos() { awk -F'\t' -v e="$1" '$4 == e { print NR; exit }' "$T"; }      # rank (line number)

run "$W/none"
[ -s "$T" ] || fail "no grades.tsv"

# every grade word
for pair in SecureCorp:TOUGH MixedNet:SOLID OfficeWiFi:FAIR HomeNet:WEAK OldRouter:WEAK \
            NETGEAR77:FLIMSY LockedWPS:WEAK FreeWiFi:OPEN LinksysWEP:OPEN TransNoPMF:WEAK \
            eduroam:SOLID RadiotapAP:FAIR H2ENet:TOUGH; do
    e=${pair%:*}; want=${pair#*:}; got=$(g 1 "$e")
    [ "$got" = "$want" ] || fail "$e expected $want got '$got'"
done

# labels / fields
[ "$(g 6 MixedNet)" = "PSK+SAE" ]   || fail "MixedNet akm"
[ "$(g 6 FreeWiFi)" = "open" ]      || fail "FreeWiFi akm open"
[ "$(g 6 LinksysWEP)" = "WEP" ]     || fail "LinksysWEP akm WEP"
[ "$(g 7 OldRouter)" = "TKIP" ]     || fail "OldRouter cipher"
[ "$(g 8 OfficeWiFi)" = "req" ]     || fail "OfficeWiFi pmf req"
[ "$(g 8 HomeNet)" = "no" ]         || fail "HomeNet pmf no"
[ "$(g 9 NETGEAR77)" = "OPEN" ]     || fail "NETGEAR77 wps open"
[ "$(g 9 LockedWPS)" = "lock" ]     || fail "LockedWPS wps lock"
awk -F'\t' '$4=="MixedNet"  && $11 ~ /TRANS/'     "$T" | grep -q . || fail "MixedNet TRANS flag"
awk -F'\t' '$4=="H2ENet"    && $11 ~ /RSNX/'      "$T" | grep -q . || fail "H2ENet RSNX flag"
awk -F'\t' '$4=="NETGEAR77" && $12 ~ /NETGEAR77/' "$T" | grep -q . || fail "NETGEAR77 device info"
awk -F'\t' '$4=="NETGEAR77" && $10 ~ /wps-pixie/' "$T" | grep -q . || fail "NETGEAR77 attacks"
awk -F'\t' '$4=="HomeNet"   && $10 ~ /deauth/'    "$T" | grep -q . || fail "HomeNet deauth attack"
[ "$(wc -l < "$T")" = 13 ] || fail "expected 13 rows got $(wc -l < "$T")"

# HASH join: a crackable handshake for OfficeWiFi (FAIR) and a DERIVE one for HomeNet
BO=$(g 3 OfficeWiFi); BH=$(g 3 HomeNet)
printf 'TRY\t600\t%s\tOfficeWiFi\tAUTH\t1\t1\tHuman\tWORDS\tnote\t123\t\n'  "$BO" >  "$W/tri"
printf 'DERIV\t800\t%s\tHomeNet\tPMKID\t1\t1\tUPC\tDERIVE\tnote\t123\t\n'   "$BH" >> "$W/tri"
run "$W/tri"
awk -F'\t' '$4=="OfficeWiFi" && $11 ~ /HASH/'    "$T" | grep -q . || fail "OfficeWiFi HASH flag"
awk -F'\t' '$4=="OfficeWiFi" && $10 ~ /hashcat/' "$T" | grep -q . || fail "OfficeWiFi hashcat attack"
awk -F'\t' '$4=="HomeNet"    && $10 ~ /keysmith/' "$T" | grep -q . || fail "HomeNet keysmith attack"
# HASH floats OfficeWiFi (FAIR 500 + 250) above a plain FAIR (RadiotapAP 500)
[ "$(pos OfficeWiFi)" -lt "$(pos RadiotapAP)" ] || fail "HASH should float OfficeWiFi above RadiotapAP"

echo "grader: ok"
