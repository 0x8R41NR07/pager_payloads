#!/bin/bash
# Lure Lab test runner against fake Pager commands: rounds rotate, the pool,
# SSID filter and collection come back exactly as before (also after a stop).
set -u
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/lab"
# fake PineAP: the pool and allow list live in files
cat > "$W/bin/fake" <<'F'
#!/bin/bash
cmd=$(basename "$0"); echo "$cmd $*" >> "$FAKE/calls.log"
case "$cmd" in
  PINEAPPLE_SSID_POOL_CLEAR) : > "$FAKE/pool"; echo 0 > "$FAKE/adv" ;;
  PINEAPPLE_SSID_POOL_START) echo 1 > "$FAKE/adv" ;;
  PINEAPPLE_SSID_POOL_STOP) echo 0 > "$FAKE/adv" ;;
  PINEAPPLE_SSID_POOL_ADD) for s in "$@"; do printf '%s\n' "$s" >> "$FAKE/pool"; done ;;
  PINEAPPLE_SSID_FILTER_ADD) shift; for s in "$@"; do printf '%s\n' "$s" >> "$FAKE/allow"; done ;;
  PINEAPPLE_SSID_FILTER_CLEAR) : > "$FAKE/allow" ;;
  PINEAPPLE_SSID_FILTER_MODE) echo "$1" > "$FAKE/mode" ;;
  PINEAPPLE_SSID_FILTER_DELETE) shift; for s in "$@"; do grep -vxF "$s" "$FAKE/allow" > "$FAKE/a.tmp"; mv "$FAKE/a.tmp" "$FAKE/allow"; done ;;
  PINEAPPLE_MIMIC_DISABLE) echo 0 > "$FAKE/mimic" ;;
  PINEAPPLE_MIMIC_ENABLE) echo 1 > "$FAKE/mimic" ;;
  curl) u="${@: -1}"
        if [[ $u == */hostapd/get_config ]]; then if [ "$(cat "$FAKE/mimic")" = 1 ]; then printf '{"pineap_disabled":false}'; else printf '{"pineap_disabled":true}'; fi
        elif [[ $u == *ssidpool* ]]; then printf '{"channel":"auto","ssid_list":['; sep=""; while IFS= read -r s; do printf '%s"%s"' "$sep" "$(printf '%s' "$s" | base64 | tr -d '\n')"; sep=,; done < "$FAKE/pool"; printf '],"interface":"wlan0open"}'
        else printf '{"mode":"%s","allowed_ssids":[' "$(cat "$FAKE/mode")"; sep=""; while IFS= read -r s; do printf '%s"%s"' "$sep" "$(printf '%s' "$s" | base64 | tr -d '\n')"; sep=,; done < "$FAKE/allow"; printf '],"denied_ssids":null}'; fi ;;
  uci) echo 1 ;;
esac
F
chmod +x "$W/bin/fake"
for c in PINEAPPLE_SSID_FILTER_CLEAR PINEAPPLE_SSID_FILTER_MODE PINEAPPLE_SSID_POOL_START PINEAPPLE_SSID_POOL_CLEAR PINEAPPLE_SSID_POOL_ADD PINEAPPLE_SSID_FILTER_ADD PINEAPPLE_SSID_FILTER_DELETE \
         PINEAPPLE_SSID_POOL_COLLECT_STOP PINEAPPLE_SSID_POOL_COLLECT_START \
         PINEAPPLE_MIMIC_DISABLE PINEAPPLE_MIMIC_ENABLE PINEAPPLE_SSID_POOL_STOP curl uci; do ln -s fake "$W/bin/$c"; done
export FAKE="$W" PATH="$W/bin:$PATH" LURELAB_DIR="$W/lab" LURELAB_DURATION=6 LURELAB_ROUND=2
printf 'Home Base\nCafé Ü\nweird\xc2\x80name\n' > "$W/pool"; cp "$W/pool" "$W/pool.orig"
echo 1 > "$W/mimic"; echo allow > "$W/mode"
printf 'Mobyklick\nRehGast\n' > "$W/allow"; cp "$W/allow" "$W/allow.orig"
printf 'Free WiFi\n# a comment\nHotel Guest\n\nAirport Free WiFi\r\nFree WiFi\n' > "$W/list.txt"
fail() { echo "runner: FAIL $*"; cat "$W/calls.log" "$W/lab/test/test.log" 2>/dev/null | tail -20; exit 1; }

# 1. full run: 3 rounds, 3 names (k=2 per round: every name ~2 rounds)
bash "$ROOT/payloads/interception/lure_lab/lurelab_test.sh" start "$W/list.txt" - rounds &
pid=$!; sleep 1
on=$(awk -F'\t' '$2 == "" { print $3; exit }' "$W/lab/test/rounds.tsv")
printf '%s\taabbccddeeff\t%s\n%s\t112233445566\tNot On Air\n' "$(date +%s)" "$on" "$(date +%s)" >> "$W/lab/live.tsv"
wait $pid
grep -q '^status=done$' "$W/lab/test/state" || fail "status"
[ "$(cat "$W/lab/test/names.txt")" = "$(printf 'Free WiFi\nHotel Guest\nAirport Free WiFi')" ] || fail "names"
[ "$(wc -l < "$W/lab/test/rounds.tsv")" = 6 ] || fail "rounds $(wc -l < "$W/lab/test/rounds.tsv")"
awk -F'\t' '$2 == "" || $2 < $1 { exit 1 }' "$W/lab/test/rounds.tsv" || fail "round ends"
for s in "Free WiFi" "Hotel Guest" "Airport Free WiFi"; do [ "$(cut -f3 "$W/lab/test/rounds.tsv" | grep -cxF "$s")" -ge 1 ] || fail "never on air: $s"; done
cmp -s "$W/pool" "$W/pool.orig" || fail "pool not restored"
cmp -s "$W/allow" "$W/allow.orig" || fail "filter not restored"
grep -q COLLECT_STOP "$W/calls.log" && grep -q COLLECT_START "$W/calls.log" || fail "collect"
grep -q MIMIC "$W/calls.log" && fail "mimic touched without nomimic"
grep -q '^mimic=on$' "$W/lab/test/state" || fail "mimic state"
[ -d "$W/lab/test/backup" ] && fail "backup left behind"
# results kept: a join to an on-air name counts, a join off air does not
R=$(sed -n 's/^results=//p' "$W/lab/test/state"); [ -n "$R" ] && [ -f "$R/results.tsv" ] || fail "no results folder"
[ "$(head -n 1 "$R/results.tsv" | cut -f2)" = ssid ] && [ "$(wc -l < "$R/results.tsv")" = 4 ] || fail "results.tsv"
for f in rounds.tsv names.txt test.log catches.tsv state; do [ -f "$R/$f" ] || fail "results missing $f"; done
[ "$(awk -F'\t' -v s="$on" '$2 == s { print $4 }' "$R/results.tsv")" = 1 ] || fail "on-air join not counted"
[ "$(sed -n 2p "$R/results.tsv" | cut -f2)" = "$on" ] || fail "the name with the join isn't ranked first"
if command -v busybox >/dev/null; then   # the Pager's sort
    printf 'z\tFree Internet\n' > "$W/bb"; busybox sort -r "$W/bb" >/dev/null || fail "busybox sort -r"
fi
[ "$(awk -F'\t' '$4 == 1' "$R/catches.tsv" | wc -l)" = 1 ] || fail "off-air join counted"

# 2. stopped mid-test: TERM restores too
: > "$W/calls.log"; LURELAB_DURATION=60 bash "$ROOT/payloads/interception/lure_lab/lurelab_test.sh" start "$W/list.txt" &
pid=$!; sleep 3; kill -TERM $pid; wait $pid
grep -q '^status=stopped$' "$W/lab/test/state" || fail "stop status"
cmp -s "$W/pool" "$W/pool.orig" || fail "pool not restored after stop"
cmp -s "$W/allow" "$W/allow.orig" || fail "filter not restored after stop"

# 3. onair: the allow list holds only the name on air, mode allow; all back after
echo deny > "$W/mode"; : > "$W/calls.log"
LURELAB_DURATION=60 LURELAB_ROUND=30 bash "$ROOT/payloads/interception/lure_lab/lurelab_test.sh" start "$W/list.txt" onair &
pid=$!; sleep 3
on=$(awk -F'\t' '$2 == "" { print $3 }' "$W/lab/test/rounds.tsv")
[ "$(cat "$W/allow")" = "$on" ] || fail "allow list is not the on-air name: $(cat "$W/allow" | tr '\n' '|') vs $on"
[ "$(cat "$W/mode")" = allow ] || fail "filter not in allow mode"
grep -q '^joinable=onair$' "$W/lab/test/state" || fail "joinable state"
kill -TERM $pid; wait $pid
cmp -s "$W/allow" "$W/allow.orig" || fail "allow list not restored after onair"
[ "$(cat "$W/mode")" = deny ] || fail "filter mode not restored"
grep -q MIMIC "$W/calls.log" && fail "mimic touched"

# 4. old 'nomimic' argument means onair now, Mimic stays as it is
echo allow > "$W/mode"; : > "$W/calls.log"
LURELAB_DURATION=4 bash "$ROOT/payloads/interception/lure_lab/lurelab_test.sh" start "$W/list.txt" nomimic
grep -q '^joinable=onair$' "$W/lab/test/state" && ! grep -q MIMIC "$W/calls.log" || fail "nomimic alias"
cmp -s "$W/allow" "$W/allow.orig" || fail "allow list not restored (alias)"

# 5. save: a finished test from an old runner (no results= key) gets its folder once
sed -i '/^results=/d' "$W/lab/test/state"; rm -rf "$W/lab/results"
bash "$ROOT/payloads/interception/lure_lab/lurelab_test.sh" save
[ "$(ls "$W/lab/results" | wc -l)" = 1 ] || fail "save made no folder"
bash "$ROOT/payloads/interception/lure_lab/lurelab_test.sh" save
[ "$(ls "$W/lab/results" | wc -l)" = 1 ] || fail "save ran twice"
# 6. all at once (default): every name in the pool for the whole test, set once
: > "$W/calls.log"
LURELAB_DURATION=60 LURELAB_ROUND=2 bash "$ROOT/payloads/interception/lure_lab/lurelab_test.sh" start "$W/list.txt" onair &
pid=$!; sleep 12
[ "$(sort "$W/pool")" = "$(sort "$W/lab/test/names.txt")" ] || fail "all: pool is not every name"
[ "$(sort "$W/allow")" = "$(sort "$W/lab/test/names.txt")" ] || fail "all: allow list is not every name"
[ "$(grep -c '^PINEAPPLE_SSID_POOL_CLEAR' "$W/calls.log")" = 1 ] || fail "all: pool cleared more than once"
grep -q '^mode=all$' "$W/lab/test/state" || fail "all: mode state"
[ "$(sed -n 's/^round=//p' "$W/lab/test/state")" -ge 2 ] || fail "all: round clock not ticking"
kill -TERM $pid; wait $pid
cmp -s "$W/pool" "$W/pool.orig" && cmp -s "$W/allow" "$W/allow.orig" || fail "all: not restored"
R=$(sed -n 's/^results=//p' "$W/lab/test/state")
awk -F'\t' 'NR > 1 && $3 < 4 { exit 1 }' "$R/results.tsv" || fail "all: every name should have the full airtime"
# 7. report.html: generated beside the TSVs on finish, self-contained, escaped
[ -f "$R/report.html" ] || fail "no report.html generated"
grep -q "<!DOCTYPE html>" "$R/report.html" || fail "report not html"
grep -q "LURE LAB" "$R/report.html" || fail "report missing title"
grep -q "Leaderboard" "$R/report.html" || fail "report missing leaderboard"
grep -qi "<script" "$R/report.html" && fail "report must have no javascript"
grep -q "http://" "$R/report.html" && fail "report must not fetch external resources"
# HTML-special SSID is escaped, never emitted raw
RD=$(mktemp -d); mkdir -p "$RD/2026-01-01_0000_esc"; E="$RD/2026-01-01_0000_esc"
printf 'rank\tssid\tairtime_s\tclients\tclients_per_hour\tasked\n1\tA&<b>\t3600\t1\t1.0\t0\n' > "$E/results.tsv"
printf 'A&<b>\n' > "$E/names.txt"; : > "$E/catches.tsv"; : > "$E/probers.tsv"
printf 'list=/x/esc.txt\nmode=all\nstatus=done\nstarted=1\nended=2\n' > "$E/state"
bash "$ROOT/payloads/interception/lure_lab/lurelab_report.sh" "$E" >/dev/null || fail "report gen failed"
grep -q "A&amp;&lt;b&gt;" "$E/report.html" || fail "ssid not html-escaped"
grep -qF "A&<b>" "$E/report.html" && fail "raw unescaped ssid in report"
rm -rf "$RD"

echo "runner: ok"
