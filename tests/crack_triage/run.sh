#!/bin/bash
# Crack Triage engine against synthetic *.22000 files (no real captures).
set -u
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
python3 "$HERE/gen.py" "$W/hs"
bash "$ROOT/payloads/general/crack_triage/cracktriage.sh" "$W/hs" "$W/out" "$ROOT/payloads/general/crack_triage/families.tsv"
T="$W/out/triage.tsv"
fail() { echo "cracktriage: FAIL $*"; echo "--- triage.tsv"; cat "$T"; exit 1; }
col() { awk -F'\t' -v e="$2" '$4 == e { print $'"$1"'; exit }' "$T"; }  # col N for essid e

# grades
[ "$(col 1 UPC1234567)"   = QUICK ] || fail "UPC should be QUICK"
[ "$(col 1 'FRITZ!Box 7490')" = TRY ] || fail "FRITZ PMKID should be TRY"
[ "$(col 1 CoffeeHouse)"  = TRY ]   || fail "CoffeeHouse AUTH should be TRY"
[ "$(col 1 MyPhoneNet)"   = TRY ]   || fail "apless CHAL should be TRY"
[ "$(col 1 RandomNet)"    = MAYBE ] || fail "plain CHAL should be MAYBE"
[ "$(col 1 NETGEAR42)"    = LONG ]  || fail "NETGEAR should be LONG"
# kinds
[ "$(col 5 UPC1234567)"   = AUTH ]  || fail "UPC kind"
[ "$(col 5 'FRITZ!Box 7490')" = PMKID ] || fail "FRITZ kind"
[ "$(col 5 MyPhoneNet)"   = CHAL ]  || fail "MyPhoneNet kind"
# CoffeeHouse: 2 hashes, 2 clients
[ "$(col 6 CoffeeHouse)"  = 2 ] || fail "CoffeeHouse hashes"
[ "$(col 7 CoffeeHouse)"  = 2 ] || fail "CoffeeHouse clients"
# flags carried through
awk -F'\t' '$4=="MyPhoneNet" && $12 ~ /apless/' "$T" | grep -q . || fail "apless flag"
awk -F'\t' '$4=="NETGEAR42" && $12 ~ /nc/' "$T" | grep -q . || fail "nc flag"
# ranking: QUICK first, LONG last, NONE/empty not present
[ "$(head -1 "$T" | cut -f4)" = UPC1234567 ] || fail "UPC should rank first"
[ "$(tail -1 "$T" | cut -f4)" = NETGEAR42 ]  || fail "NETGEAR should rank last"
[ "$(wc -l < "$T")" = 6 ] || fail "6 networks expected, got $(wc -l < "$T")"
# best.22000: one hash per crackable network, in rank order
[ "$(wc -l < "$W/out/best.22000")" = 6 ] || fail "best.22000 should have 6 lines"
grep -q '^WPA\*' "$W/out/best.22000" || fail "best.22000 not a hash file"
# captures.tsv: 7 hash rows (CoffeeHouse has 2)
[ "$(wc -l < "$W/out/captures.tsv")" = 7 ] || fail "captures.tsv rows"
echo "cracktriage: ok"
