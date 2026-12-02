#!/bin/bash
# Lure Lab A/B test runner. Started detached (setsid) by payload.sh.
#
#   lurelab_test.sh start <list.txt> [onair] [all|rounds]
#                                      run a test in the background; onair lets
#                                      only the names on air be joined (the SSID
#                                      allow list follows the rounds); all (the
#                                      default) puts every name on air at once,
#                                      rounds gives them turns
#   lurelab_test.sh save               keep the results of a finished test that
#                                      has none yet (payload.sh calls it)
#   lurelab_test.sh restore            put pool, SSID filter and collection back
#                                      (after a crash; payload.sh calls it)
#
# all: every name on air for the whole test, side by side, so a person
# picks between them in the Wi-Fi list. The ROUND clock still ticks for the
# bookkeeping (airtime, probers), the pool doesn't change.
#
# rounds: the names go on air in ROUND-second rounds, in turn, for DURATION seconds. Every name gets
# the same airtime spread over the same hours, so a name doesn't win just
# because it ran at lunchtime. While a test runs, the SSID pool holds only the
# names on air; afterwards the original pool comes back byte for byte.
#
# Mimic stays on: it is what lets a client join a pool name at all (with Mimic
# off the Pager only beacons the names and nobody can connect). To keep Mimic
# from pulling devices onto other names, onair mode switches the SSID filter to
# allow mode and keeps only the names on air in the allow list.
#
# Files in $LAB/test/:
#   state       key=value: status (running|done|stopped), pid, list, started,
#               ends, round, rounds, per_round
#   names.txt   the names under test
#   rounds.tsv  start \t end \t name     one line per name per round (end
#               empty while on air)
#   probers.tsv name \t devices that probed for it since the start
#   backup/     pool.b64 (PineAP's base64 list), filter_mode, filter.b64,
#               added_filter.txt, collect, filter_owned (onair: the allow
#               list follows the rounds), mimic_off (tests before 0.3)

DURATION=${LURELAB_DURATION:-14400}    # 4 h
ROUND=${LURELAB_ROUND:-600}            # 10 min
LAB=${LURELAB_DIR:-/root/loot/lurelab}
T="$LAB/test"
B="$T/backup"
RECON_DB=/root/recon/recon.db
API_SOCK=/tmp/api.sock

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

# Where this script (and lurelab_report.sh beside it) live. payload.sh
# runs us as an explicit path, so BASH_SOURCE/$0 are reliable here.
SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)
REPORT="$SELF_DIR/lurelab_report.sh"

log() { echo "$(date +%s) $*" >> "$T/test.log"; }
setkv() {   # setkv key value: rewrite one key in state
    touch "$T/state"
    grep -v "^$1=" "$T/state" > "$T/state.tmp"; echo "$1=$2" >> "$T/state.tmp"; mv "$T/state.tmp" "$T/state"
}
getkv() { sed -n "s/^$1=//p" "$T/state" 2>/dev/null | tail -n 1; }
api() { curl -s --unix-socket "$API_SOCK" "http://localhost/api/$1"; }
# pull a JSON string array out of an API answer: api_list <json> <key>
api_list() { printf '%s' "$1" | tr -d '\n' | sed -n "s/.*\"$2\":\[\([^]]*\)\].*/\1/p" | tr ',' '\n' | tr -d '"' | grep -v '^$'; }

backup() {
    mkdir -p "$B"
    api_list "$(api pineap/ssidpool/get_config)" ssid_list > "$B/pool.b64"
    local f; f=$(api pineap/ssidfilter/get_config)
    printf '%s' "$f" | sed -n 's/.*"mode":"\([a-z]*\)".*/\1/p' > "$B/filter_mode"
    api_list "$f" allowed_ssids > "$B/filter.b64"
    uci -q get pineapd.@pineapd[0].autossidpool > "$B/collect" || echo 0 > "$B/collect"
    : > "$B/added_filter.txt"
    rm -f "$B/mimic_off" "$B/filter_owned"
    log "backup: $(wc -l < "$B/pool.b64") pool SSIDs, filter $(cat "$B/filter_mode") with $(wc -l < "$B/filter.b64"), collect $(cat "$B/collect")"
}

restore() {
    [ -d "$B" ] || return 0
    PINEAPPLE_SSID_POOL_CLEAR >/dev/null 2>&1
    local s n=0
    while IFS= read -r b64; do
        [ -n "$b64" ] || continue
        s=$(printf '%s' "$b64" | base64 -d 2>/dev/null) || continue
        [ -n "$s" ] && PINEAPPLE_SSID_POOL_ADD "$s" >/dev/null 2>&1 && n=$((n + 1))
    done < "$B/pool.b64"
    if [ -f "$B/filter_owned" ]; then
        # onair: put the whole allow list and the filter mode back
        PINEAPPLE_SSID_FILTER_CLEAR allow >/dev/null 2>&1
        while IFS= read -r b64; do
            [ -n "$b64" ] || continue
            s=$(printf '%s' "$b64" | base64 -d 2>/dev/null) || continue
            [ -n "$s" ] && PINEAPPLE_SSID_FILTER_ADD allow "$s" >/dev/null 2>&1
        done < "$B/filter.b64"
        local m; m=$(cat "$B/filter_mode" 2>/dev/null)
        [ -n "$m" ] && PINEAPPLE_SSID_FILTER_MODE "$m" >/dev/null 2>&1
    else
        while IFS= read -r s; do
            [ -n "$s" ] && PINEAPPLE_SSID_FILTER_DELETE allow "$s" >/dev/null 2>&1
        done < "$B/added_filter.txt"
    fi
    [ "$(cat "$B/collect" 2>/dev/null)" = 1 ] && PINEAPPLE_SSID_POOL_COLLECT_START >/dev/null 2>&1
    # advertising can't be read back, so a test always ends with it off;
    # clearing the pool switches it off too, so stop only after the refill
    PINEAPPLE_SSID_POOL_STOP >/dev/null 2>&1
    [ -f "$B/mimic_off" ] && PINEAPPLE_MIMIC_ENABLE >/dev/null 2>&1 && log "mimic back on"
    log "restored: $n pool SSIDs, filter, collect $(cat "$B/collect" 2>/dev/null)"
    rm -rf "$B"
}

# how many different devices probed for each test name since the start
probers() {
    [ -f "$RECON_DB" ] && command -v sqlite3 >/dev/null 2>&1 || return
    cp "$RECON_DB" /tmp/lurelab_probe.db 2>/dev/null || return
    local since; since=$(getkv started)
    : > "$T/probers.tmp"
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        local hex; hex=$(printf '%s' "$s" | hexdump -v -e '1/1 "%02x"')
        local n; n=$(sqlite3 -readonly /tmp/lurelab_probe.db \
            "SELECT count(DISTINCT wifi_device) FROM ssid WHERE type=4 AND time>=$since AND ssid=X'$hex';" 2>/dev/null)
        printf '%s\t%s\n' "$s" "${n:-0}" >> "$T/probers.tmp"
    done < "$T/names.txt"
    mv "$T/probers.tmp" "$T/probers.tsv"
    rm -f /tmp/lurelab_probe.db
}

# Keep every test: $LAB/results/<date>_<time>_<list>/ with
#   results.tsv  rank, ssid, airtime_s, clients, clients_per_hour, asked
#   catches.tsv  every join during the test (epoch, client, ssid, counted 1/0)
#   rounds.tsv, names.txt, probers.tsv, test.log, state
# A join counts for a name while that name was on air (+2 min grace), each
# client once per name: the same rule as the TEST tab.
save_results() {
    local since; since=$(getkv started)
    local dir; dir="$LAB/results/$(date -d "@$since" +%Y-%m-%d_%H%M 2>/dev/null || date +%Y-%m-%d_%H%M)_$(basename "$(getkv list)" .txt)"
    mkdir -p "$dir"
    # joins: the alert's live log, plus PineAP's own record (if the alert was off)
    {
        awk -F'\t' -v s="$since" '$1 >= s' "$LAB/live.tsv" 2>/dev/null
        if [ -f "$RECON_DB" ] && command -v sqlite3 >/dev/null 2>&1 && cp "$RECON_DB" /tmp/lurelab_res.db 2>/dev/null; then
            sqlite3 -readonly -separator "$(printf '\t')" /tmp/lurelab_res.db \
                "SELECT connected_time, lower(replace(cast(mac AS TEXT), ':', '')), cast(ssid AS TEXT)
                 FROM hostap_client WHERE connected_time >= $since AND length(ssid) > 0;" 2>/dev/null
            rm -f /tmp/lurelab_res.db
        fi
    } | sort -n | awk -F'\t' '!seen[$1 FS $2 FS $3]++' > "$dir/joins.tmp"
    touch "$T/probers.tsv"
    awk -F'\t' -v OFS='\t' -v dir="$dir" '
        FILENAME ~ /rounds.tsv$/ { n++; ra[n] = $1; rb[n] = $2; rs[n] = $3; air[$3] += $2 - $1; next }
        FILENAME ~ /probers.tsv$/ { asked[$1] = $2; next }
        FILENAME ~ /names.txt$/ { order[++nn] = $0; next }
        {
            hit = 0
            for (i = 1; i <= n; i++) if (rs[i] == $3 && $1 >= ra[i] && $1 <= rb[i] + 120) { hit = 1; break }
            if (hit && !((($3) SUBSEP ($2)) in got)) { got[$3, $2] = 1; cl[$3]++ }
            print $1, $2, $3, hit > (dir "/catches.tsv")
        }
        END {
            for (i = 1; i <= nn; i++) {
                s = order[i]; a = air[s] + 0; rate = (a > 0) ? cl[s] * 3600 / a : 0
                out = dir "/rank.tmp"
                # zero-padded key first: a plain reverse sort ranks by clients/hour, then asked
                # (busybox sort mis-sorts -k4,4gr when the names contain spaces)
                printf "%09d%09d\t%s\t%d\t%d\t%.1f\t%d\n", int(rate * 10 + 0.5), asked[s] + 0, s, a, cl[s] + 0, rate, asked[s] + 0 > out
            }
        }
    ' "$T/rounds.tsv" "$T/probers.tsv" "$T/names.txt" "$dir/joins.tmp"
    touch "$dir/catches.tsv" "$dir/rank.tmp"
    { printf 'rank\tssid\tairtime_s\tclients\tclients_per_hour\tasked\n'
      sort -r "$dir/rank.tmp" | cut -f2- | awk -F'\t' -v OFS='\t' '{ print NR, $0 }'; } > "$dir/results.tsv"
    rm -f "$dir/joins.tmp" "$dir/rank.tmp"
    cp "$T/rounds.tsv" "$T/names.txt" "$dir/" 2>/dev/null
    cp "$T/probers.tsv" "$dir/" 2>/dev/null
    setkv results "$dir"
    cp "$T/state" "$dir/state"
    log "results: $dir"
    # self-contained report.html beside the TSVs; never let it break teardown
    if [ -x "$REPORT" ]; then "$REPORT" "$dir" >> "$T/test.log" 2>&1 || log "report: failed";
    elif [ -n "$REPORT" ] && [ -f "$REPORT" ]; then bash "$REPORT" "$dir" >> "$T/test.log" 2>&1 || log "report: failed"; fi
}

finish() {   # $1 = done|stopped
    trap - TERM INT
    local now; now=$(date +%s)
    # close the round that was on air
    awk -F'\t' -v OFS='\t' -v now="$now" '$2 == "" { $2 = now } { print }' "$T/rounds.tsv" > "$T/rounds.tmp" && mv "$T/rounds.tmp" "$T/rounds.tsv"
    probers
    setkv status "$1"; setkv ended "$now"
    save_results
    restore
    log "test $1"
    cp "$T/test.log" "$(getkv results)/" 2>/dev/null
    exit 0
}

# Mimic = hostapd's PineAP mode ("pineap_disabled":false while Mimic is on)
mimic_on() { api pineap/hostapd/get_config | tr -d ' \n' | grep -q '"pineap_disabled":false'; }

# onair: only these names may be joined (allow list = the names on air)
allow_only() {
    PINEAPPLE_SSID_FILTER_CLEAR allow >/dev/null 2>&1
    local s; for s in "$@"; do PINEAPPLE_SSID_FILTER_ADD allow "$s" >/dev/null 2>&1; done
}

run() {
    local list="$1" onair="$2" mode="${3:-all}"
    [ "$onair" = nomimic ] && onair=onair     # payload.sh before 0.3
    [ "$mode" = rounds ] || mode=all
    mkdir -p "$T"
    rm -f "$T"/state "$T"/rounds.tsv "$T"/probers.tsv "$T"/test.log
    tr -d '\r' < "$list" | sed 's/[[:space:]]*$//' | grep -v '^$' | grep -v '^#' | awk '!seen[$0]++' | head -n 200 > "$T/names.txt"
    local n; n=$(wc -l < "$T/names.txt")
    [ "$n" -gt 0 ] || { log "empty list"; exit 1; }
    local rounds=$((DURATION / ROUND)) k
    k=$(( (2 * n + rounds - 1) / rounds ))      # names per round: every name on air at least ~2 rounds
    [ "$k" -lt 1 ] && k=1
    [ "$k" -gt "$n" ] && k=$n
    [ "$mode" = all ] && k=$n
    local start; start=$(date +%s)
    setkv status running; setkv pid $$; setkv list "$(basename "$list")"; setkv started "$start"
    setkv ends $((start + rounds * ROUND)); setkv rounds "$rounds"; setkv per_round "$k"; setkv round 0; setkv mode "$mode"
    : > "$T/rounds.tsv"
    backup
    trap 'finish stopped' TERM INT
    PINEAPPLE_SSID_POOL_COLLECT_STOP >/dev/null 2>&1
    setkv mimic "$(mimic_on && echo on || echo off)"
    mimic_on || log "warning: Mimic is off, clients can't join the test names"
    if [ "$onair" = onair ]; then
        touch "$B/filter_owned"
        PINEAPPLE_SSID_FILTER_MODE allow >/dev/null 2>&1
        setkv joinable onair
        log "on air only: the allow list follows the rounds"
    elif [ "$(cat "$B/filter_mode")" = allow ]; then
        # in allow mode only listed SSIDs may be joined: allow the test names for the test
        setkv joinable all
        while IFS= read -r s; do
            local b; b=$(printf '%s' "$s" | base64 | tr -d '\n')
            grep -qxF "$b" "$B/filter.b64" && continue
            PINEAPPLE_SSID_FILTER_ADD allow "$s" >/dev/null 2>&1 && printf '%s\n' "$s" >> "$B/added_filter.txt"
        done < "$T/names.txt"
    fi
    [ -n "$(getkv joinable)" ] || setkv joinable all
    log "test start ($mode): $n names, $rounds rounds of ${ROUND}s, $k per round"
    local r=0
    while [ "$r" -lt "$rounds" ]; do
        local now; now=$(date +%s)
        # all: the pool is set once and stays; rounds: a new set every round
        local change=1; [ "$mode" = all ] && [ "$r" -gt 0 ] && change=0
        [ "$change" = 1 ] && PINEAPPLE_SSID_POOL_CLEAR >/dev/null 2>&1
        local j=0 on=()
        while [ "$j" -lt "$k" ]; do
            local s; s=$(sed -n "$(( (r * k + j) % n + 1 ))p" "$T/names.txt")
            [ "$change" = 1 ] && PINEAPPLE_SSID_POOL_ADD "$s" >/dev/null 2>&1
            printf '%s\t\t%s\n' "$now" "$s" >> "$T/rounds.tsv"
            on+=("$s")
            j=$((j + 1))
        done
        if [ "$change" = 1 ]; then
            [ -f "$B/filter_owned" ] && allow_only "${on[@]}"
            # clearing the pool stops advertising: start it again
            PINEAPPLE_SSID_POOL_START >/dev/null 2>&1
        fi
        setkv round $((r + 1))
        local until=$((start + (r + 1) * ROUND))
        while [ "$(date +%s)" -lt "$until" ]; do sleep 5 & wait $!; done
        now=$(date +%s)
        awk -F'\t' -v OFS='\t' -v now="$now" '$2 == "" { $2 = now } { print }' "$T/rounds.tsv" > "$T/rounds.tmp" && mv "$T/rounds.tmp" "$T/rounds.tsv"
        probers
        r=$((r + 1))
    done
    finish done
}

case "$1" in
    start) mkdir -p "$T"; run "$2" "$3" "$4" ;;
    save) [ -s "$T/rounds.tsv" ] && [ "$(getkv status)" != running ] && [ -z "$(getkv results)" ] || exit 0
          save_results; cp "$T/test.log" "$(getkv results)/" 2>/dev/null ;;
    restore) mkdir -p "$T"; restore; [ "$(getkv status)" = running ] && setkv status stopped ;;
    *) echo "usage: $0 start <list.txt> [onair|-] [all|rounds] | save | restore" >&2; exit 2 ;;
esac
