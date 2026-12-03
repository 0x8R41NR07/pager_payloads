#!/bin/bash
# Title: Lure Lab
# Description: Which bait SSIDs actually catch clients: leaderboard, live catches, prune the pool
# Author: 0x8R41NR07
# Version: 1.0
# Category: interception
#
# Reads PineAP's own record of clients that joined the Pager's APs
# (recon.db, table hostap_client) plus the live log written by the
# "Lure Lab catch log" alert payload, and shows them on a full-screen
# leaderboard. Dropping or adding pool SSIDs always asks first.
#
# A/B test: drop text files (one SSID per line) into /root/loot/lurelab/lists/.
# Lure Lab opens on the list picker: A starts a test. It runs while Lure Lab
# is open (max 4 h; all names on air at once, or in 10 min rounds); leaving Lure Lab ends
# it and puts pool, allow list and collection back. Mimic must be on: it is
# what lets clients join the test names.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"
LOOT=/root/loot/lurelab
TMP=/tmp/lurelab
RECON_DB=/root/recon/recon.db
ALERT_DIR=/root/payloads/alerts/pineapple_client_connected/lure_lab
mkdir -p "$LOOT" "$TMP"

DIR=""
for d in "$(dirname "${BASH_SOURCE[0]}")" "$(dirname "$0")" "$PAYLOAD_HOME" \
         /root/payloads/user/interception/lure_lab /mmc/root/payloads/user/interception/lure_lab; do
    if [ -n "$d" ] && [ -x "$d/bin/lurelab-ui" ]; then DIR=$(cd "$d" && pwd); break; fi
done
if [ -z "$DIR" ]; then
    ERROR_DIALOG "Lure Lab screen not found; reinstall to /root/payloads/user/interception/lure_lab"
    exit 1
fi
UI="$DIR/bin/lurelab-ui"
RUNNER="$DIR/lurelab_test.sh"
T="$LOOT/test"
mkdir -p "$LOOT/lists"
if [ -z "$(ls -A "$LOOT/lists" 2>/dev/null)" ]; then
    printf '%s\n' "# one SSID per line; lines starting with # are skipped" \
        "Free WiFi" "Airport Free WiFi" "Hotel Guest" "FREE WIFI - no login" "Guest" > "$LOOT/lists/example.txt"
fi

test_running() {
    [ "$(sed -n 's/^status=//p' "$T/state" 2>/dev/null | tail -n 1)" = running ] || return 1
    local pid; pid=$(sed -n 's/^pid=//p' "$T/state" | tail -n 1)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}
# a test that died with the Pager (power off, crash) leaves the test pool on air
if [ -d "$T/backup" ] && ! test_running; then
    bash "$RUNNER" restore
    LOG yellow "Lure Lab: put your SSID pool back after an interrupted test."
fi
test_running || bash "$RUNNER" save    # a finished test without a results folder

# the lists the TEST tab offers: file name \t names in it
list_lists() {
    : > "$TMP/lists.tsv"
    for f in "$LOOT"/lists/*.txt; do
        [ -f "$f" ] || continue
        printf '%s\t%s\n' "$(basename "$f")" "$(tr -d '\r' < "$f" | grep -v '^#' | grep -c '[^[:space:]]')" >> "$TMP/lists.tsv"
    done
    cp "$TMP/lists.tsv" "$LOOT/lists.tsv"
}

# while a test runs, pool edits go to the saved pool that comes back afterwards
pool_edit() {   # pool_edit ADD|DROP <ssid>
    if test_running && [ -f "$T/backup/pool.b64" ]; then
        local b; b=$(printf '%s' "$2" | base64 | tr -d '\n')
        grep -vxF "$b" "$T/backup/pool.b64" > "$TMP/pool.b64"
        [ "$1" = ADD ] && printf '%s\n' "$b" >> "$TMP/pool.b64"
        cat "$TMP/pool.b64" > "$T/backup/pool.b64"
    elif [ "$1" = DROP ]; then PINEAPPLE_SSID_POOL_DELETE "$2" >/dev/null 2>&1
    else PINEAPPLE_SSID_POOL_ADD "$2" >/dev/null 2>&1; fi
}

# PineAP's history of catches, from a copy of its database (never the live file)
export_history() {
    : > "$TMP/history.tsv"
    [ -f "$RECON_DB" ] && command -v sqlite3 >/dev/null 2>&1 || return
    cp "$RECON_DB" "$TMP/recon.db" 2>/dev/null || return
    sqlite3 -readonly -separator "$(printf '\t')" "$TMP/recon.db" \
        "SELECT connected_time, lower(replace(cast(mac AS TEXT), ':', '')),
                replace(replace(replace(cast(ssid AS TEXT), char(9), ' '), char(10), ' '), char(13), ' ')
         FROM hostap_client WHERE connected_time > 0 AND length(ssid) > 0 ORDER BY connected_time;" \
        > "$TMP/history.tsv" 2>/dev/null
    rm -f "$TMP/recon.db"
}

# The pool now, with the time each SSID was first seen in it (kept across runs)
update_pool() {
    PINEAPPLE_SSID_POOL_LIST 2>/dev/null | tr -d '\r' | grep -v '^$' > "$TMP/pool.now"
    touch "$LOOT/pool.tsv"
    awk -F'\t' -v now="$(date +%s)" '
        FNR == NR { seen[$1] = $2; next }
        { since = ($0 in seen) ? seen[$0] : now; printf "%s\t%s\n", $0, since }
    ' "$LOOT/pool.tsv" "$TMP/pool.now" > "$TMP/pool.tsv" && mv "$TMP/pool.tsv" "$LOOT/pool.tsv"
}

tz_seconds() {
    local z; z=$(date +%z)
    local s=1; [ "${z:0:1}" = "-" ] && s=-1
    echo $(( s * (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) ))
}

# leaving Lure Lab ends a running test; the runner restores everything.
# stop_test wait: B on the board (goodbye screen stays up during the restore)
# stop_test nowait: the Pager's STOP button; the runner is detached and
# finishes the restore on its own, the screen must be handed back at once
stop_test() {
    test_running || return 0
    local pid; pid=$(sed -n 's/^pid=//p' "$T/state" | tail -n 1)
    kill -TERM "$pid" 2>/dev/null
    [ "$1" = nowait ] && return 0
    for _ in $(seq 1 60); do test_running || break; sleep 1; done
}

taken=0
release() { [ "$taken" = 1 ] && UI_RELEASE >/dev/null 2>&1; taken=0; }
trap 'stop_test wait; release' EXIT                 # B: goodbye screen stays up during the restore
trap 'trap - EXIT; release; stop_test nowait; exit 0' INT TERM   # STOP button: screen back first

if [ ! -f "$ALERT_DIR/payload.sh" ]; then
    LOG yellow "Live catches need the alert payload 'Lure Lab catch log'."
fi
touch "$LOOT/live.tsv"

view=9                               # open on the list picker
splash="$DIR/bin/splash.raw"; [ -f "$splash" ] || splash=""
bye="$DIR/bin/splash2.raw"; [ -f "$bye" ] || bye=""
while :; do
    export_history
    test_running || update_pool      # during a test the pool holds only test names
    list_lists
    rm -f "$TMP/out.txt"
    if ! UI_TAKEOVER >/dev/null 2>&1; then
        ERROR_DIALOG "Couldn't take over the screen."
        exit 1
    fi
    taken=1
    "$UI" "$TMP/history.tsv" "$LOOT/live.tsv" "$LOOT/pool.tsv" "$TMP/out.txt" "$(tz_seconds)" 0 "$view" "$splash" "$LOOT" "$bye" 2>> "$LOOT/ui.log"
    rc=$?
    splash=""                        # only on the first start
    release
    case $rc in
        0) break ;;
        10|11)
            action=$(head -n 1 "$TMP/out.txt")
            tail -n +2 "$TMP/out.txt" > "$TMP/ssids.txt"
            n=$(grep -c . "$TMP/ssids.txt")
            [ "$n" -gt 0 ] || continue
            if [ "$action" = DROP ]; then
                if [ "$n" = 1 ]; then q="Drop \"$(head -n 1 "$TMP/ssids.txt")\" from the SSID pool?"; else q="Drop $n SSIDs from the SSID pool?"; fi
            else
                q="Add \"$(head -n 1 "$TMP/ssids.txt")\" to the SSID pool?"
            fi
            resp=$(CONFIRMATION_DIALOG "$q")
            if [ "$resp" = "$DUCKYSCRIPT_USER_CONFIRMED" ]; then
                while IFS= read -r s; do
                    [ -n "$s" ] || continue
                    pool_edit "$action" "$s"
                    printf '%s\t%s\t%s\n' "$(date +%s)" "$action" "$s" >> "$LOOT/actions.tsv"
                done < "$TMP/ssids.txt"
            fi
            [ "$action" = ADD ] && [ -s "$T/state" ] && view=2 || view=0 ;;
        12)
            test_running || bash "$RUNNER" save
            list=$(sed -n 2p "$TMP/out.txt")
            mm=-; [ "$(sed -n 3p "$TMP/out.txt")" = 1 ] && mm=onair
            mode=$(sed -n 4p "$TMP/out.txt"); [ "$mode" = rounds ] || mode=all
            f="$LOOT/lists/$(basename "$list")"
            view=2
            if test_running; then ERROR_DIALOG "A test is already running."; continue; fi
            [ -f "$f" ] || { ERROR_DIALOG "List not found: $list"; continue; }
            printf '%s\n%s\n%s\n' "$(basename "$f")" "$([ "$mm" = onair ] && echo 1 || echo 0)" "$mode" > "$LOOT/last.txt"
            setsid bash "$RUNNER" start "$f" "$mm" "$mode" </dev/null >/dev/null 2>&1 &
            for _ in 1 2 3 4 5 6 7 8 9 10; do test_running && break; sleep 1; done
            test_running || ERROR_DIALOG "The test didn't start, see $T/test.log" ;;
        13)
            view=2
            stop_test ;;
        *)
            ERROR_DIALOG "Lure Lab screen stopped (code $rc), see $LOOT/ui.log"
            break ;;
    esac
done
exit 0
