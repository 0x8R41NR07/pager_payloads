#!/usr/bin/env bash
# Off-device tests for AP Dossier's engine (apdossier.sh).
# No real captures, no device: synthetic grader/triage fixtures only.
#   tests/ap_dossier/run.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
ENGINE="$ROOT/payloads/recon/access_point/ap_dossier/apdossier.sh"
F="$HERE/fixtures"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
no()  { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; }
kv()  { awk -F'\t' -v k="$1" '$1==k{print $2; exit}' "$2"; }
want(){ # want <key> <expected> <kvfile> <label>
    local g; g=$(kv "$1" "$3"); [ "$g" = "$2" ] && ok "$4 ($1=$2)" || no "$4: $1='$g' want '$2'"; }
has(){ grep -qF "$2" "$1" && ok "$3" || no "$3 (missing: $2)"; }

echo "AP Dossier engine tests"

# ---- scenario 1: full join (grader + crack triage), with a sibling ----
O1="$TMP/full"
_RECON_SELECTED_AP_SSID="HomeNet" _RECON_SELECTED_AP_OUI="AVM GmbH" \
_RECON_SELECTED_AP_CHANNEL="6" _RECON_SELECTED_AP_FREQ="2437" _RECON_SELECTED_AP_RSSI="-48" \
_RECON_SELECTED_AP_ENCRYPTION_TYPE="WPA2-PSK" _RECON_SELECTED_AP_CLIENT_COUNT="2" \
_RECON_SELECTED_AP_HIDDEN="no" _RECON_SELECTED_AP_TIMESTAMP="1733220000" _RECON_SELECTED_AP_PACKETS="142" \
APD_GRADES="$F/grades.tsv" APD_TRIAGE="$F/triage.tsv" APD_CAPTURES="$F/captures.tsv" \
APD_RECONDB="/nonexistent.db" APD_LURE="/nonexistent" APD_PULSE="/nonexistent" \
bash "$ENGINE" "c0:c7:0a:4c:6c:a0" "$O1" >/dev/null 2>&1
want grade   WEAK            "$O1/dossier.kv" "grade joined from Grader"
want bssid   c0c70a4c6ca0    "$O1/dossier.kv" "BSSID normalised to 12-hex"
want graded  1               "$O1/dossier.kv" "graded flag set"
want hs      1               "$O1/dossier.kv" "handshake detected"
want hs_kind AUTH            "$O1/dossier.kv" "best handshake kind"
want hs_captures 3           "$O1/dossier.kv" "capture count"
want siblings 1              "$O1/dossier.kv" "one sibling radio found"
want sources "grader,cracktriage" "$O1/dossier.kv" "both sources listed"
[ "$(kv siblings "$O1/dossier.kv")" = 1 ] && \
  { grep -qF "c0c70a4c6ca1	HomeNet-5G" "$O1/siblings.tsv" && ok "sibling is the 5G radio" || no "sibling row"; }
has "$O1/report.html" 'background:#ffb547">WEAK' "report.html grade badge coloured"
has "$O1/report.html" 'AUTH held'               "report.html handshake"
has "$O1/report.html" 'HomeNet-5G'              "report.html sibling"
has "$O1/dossier.txt" 'GRADE    WEAK'           "dossier.txt grade line"

# ---- scenario 2: context-menu only, no sibling payloads present ----
O2="$TMP/envonly"
_RECON_SELECTED_AP_SSID="CoffeeWiFi" _RECON_SELECTED_AP_CHANNEL="1" \
_RECON_SELECTED_AP_ENCRYPTION_TYPE="OPEN" _RECON_SELECTED_AP_CLIENT_COUNT="0" \
APD_GRADES="/nonexistent" APD_TRIAGE="/nonexistent" APD_CAPTURES="/nonexistent" \
APD_RECONDB="/nonexistent.db" APD_LURE="/nonexistent" APD_PULSE="/nonexistent" \
bash "$ENGINE" "aa:bb:cc:dd:ee:00" "$O2" >/dev/null 2>&1
want graded   0       "$O2/dossier.kv" "no grade without Grader"
want hs       0       "$O2/dossier.kv" "no handshake without Crack Triage"
want siblings 0       "$O2/dossier.kv" "no siblings without Grader list"
want sources  none    "$O2/dossier.kv" "sources=none"
want ssid     CoffeeWiFi "$O2/dossier.kv" "SSID still from env"
has  "$O2/report.html" 'UNGRADED' "report.html still renders ungraded"
if python3 - "$O2/report.html" <<'PY'
import sys, html.parser
class P(html.parser.HTMLParser):
    VOID = {'meta','br','hr','img','input','link'}
    def __init__(self): super().__init__(); self.st=[]
    def handle_starttag(self, t, a):
        if t not in self.VOID: self.st.append(t)
    def handle_endtag(self, t):
        if t in self.st:
            while self.st and self.st.pop()!=t: pass
p=P(); p.feed(open(sys.argv[1]).read())
sys.exit(1 if p.st else 0)
PY
then ok "report.html well-formed (env-only)"; else no "report.html malformed"; fi

# ---- scenario 4: recon.db wired, sparse env (only a BSSID) ----
if command -v sqlite3 >/dev/null 2>&1; then
    DB="$TMP/recon.db"; sqlite3 "$DB" < "$F/recon_schema.sql"
    O4="$TMP/recon"
    APD_GRADES="$F/grades.tsv" APD_TRIAGE="/nonexistent" APD_CAPTURES="/nonexistent" \
    APD_RECONDB="$DB" APD_LURE="/nonexistent" APD_PULSE="/nonexistent" \
    bash "$ENGINE" "c0:c7:0a:4c:6c:a0" "$O4" >/dev/null 2>&1
    want recon_ok    1          "$O4/dossier.kv" "recon.db resolved the AP"
    want ssid        HomeNet    "$O4/dossier.kv" "SSID filled from recon.db beacon"
    want chan        6          "$O4/dossier.kv" "channel filled from recon.db"
    want rssi        -48        "$O4/dossier.kv" "signal filled from wifi_device"
    want recon_clients 2        "$O4/dossier.kv" "two handshake-confirmed clients"
    want recon_handshakes 2     "$O4/dossier.kv" "two handshakes on the AP"
    want siblings    1          "$O4/dossier.kv" "sibling (db+Grader merged, deduped)"
    [ "$(wc -l < "$O4/clients.tsv")" = 2 ] && ok "clients.tsv has 2 rows" || no "clients.tsv row count"
    grep -q '^11aa22bb33cc	handshake' "$O4/clients.tsv" && ok "client MAC normalised + via=handshake" || no "client row format"
    grep -qF 'recondb' <(kv sources "$O4/dossier.kv") && ok "recondb in sources" || no "recondb source"
    has "$O4/report.html" 'captured handshake' "report.html clients card"
else
    echo "  skip recon.db scenario (no sqlite3)"
fi

# ---- scenario 3: no BSSID at all -> exit 2 ----
( APD_GRADES="/nonexistent" bash "$ENGINE" "" "$TMP/none" ) >/dev/null 2>&1
[ $? -eq 2 ] && ok "no BSSID exits 2" || no "no-BSSID exit code"

echo "----"
echo "PASS $pass  FAIL $fail"
[ "$fail" -eq 0 ]
