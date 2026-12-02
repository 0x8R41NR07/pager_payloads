#!/bin/bash
# Pulse capture daemon. Started detached by payload.sh so a run can last
# days without holding the Pager UI.
#
#   pulse_capture.sh <run_dir>          capture until END / battery floor / TERM
#   pulse_capture.sh report <run_dir>   (re)build report.txt, summary.txt, hourly.csv
#
# run_dir/run.conf provides IFACE BUCKET TZOFF END BATTERY_FLOOR HIST_RES FINE_RES
# IDENT DATA_FRAMES OUI WWW BT BT_POLL BT_MIN_RSSI BTCO BTUUID.
#
# Two captures (probe requests with full hex; data frames, header only) and,
# with BT=1, a poll of blue5 (the Pager's Bluetooth scanner) are joined to one
# line per frame/device and share a FIFO into a single parser. Every
# minute the capture is alive a heartbeat (epoch,battery) is written; the
# report treats minutes without one as gaps, not as "nobody".

DIR=$(cd "$(dirname "$0")" && pwd)
PIDFILE=/tmp/pulse.pid

report() {
    local run=$1
    . "$run/run.conf"
    awk -v RUN="$run" -v TZOFF="$TZOFF" -v BUCKET="$BUCKET" \
        -v SUMMARY="$run/summary.txt" -v HOURLY="$run/hourly.csv" \
        -f "$DIR/pulse_report.awk" > "$run/report.txt"
}

if [ "$1" = "report" ]; then
    report "$2"
    exit
fi

RUN=$1
. "$RUN/run.conf"
STARTED=$(date +%s)
# Salt for MAC hashes lives only in this process: presence.csv can't
# practically be reversed to MACs, and runs can't be linked to each other.
# (the Pager's busybox has hexdump but no od)
SALT=$(hexdump -n4 -e '"%u"' /dev/urandom 2>/dev/null)
[ -n "$SALT" ] || SALT=$(od -An -N4 -tu4 /dev/urandom 2>/dev/null | tr -d ' ')
[ -n "$SALT" ] || SALT=$((RANDOM * 32768 + RANDOM))
STATE=/tmp/pulse                      # RAM: FIFO and capture pids
FEED="$STATE/feed"
PARSE_PID=""; PROBE_PID=""; DATA_PID=""; BT_PID=""

log() { echo "$(date +%s),$*" >> "$RUN/events.csv"; }

write_status() {   # $1 = true|false (running)
    [ -n "$WWW" ] || return
    printf '{"running":%s,"hb":%s,"started":%s,"end":%s,"battery":%s,"tz":%s,"bucket":%s,"hist_res":%s,"fine_res":%s,"ident":%s,"bt":%s}\n' \
        "$1" "$(date +%s)" "$STARTED" "$END" "${batt:-null}" "$TZOFF" "$BUCKET" "$HIST_RES" "${FINE_RES:-0}" "$IDENT" "${BT:-0}" \
        > "$WWW/status.json.tmp" && mv -f "$WWW/status.json.tmp" "$WWW/status.json"
}

capture() {   # $1 = P|D: run tcpdump + joiner into the FIFO, pid in $STATE/tcpdump.$1
    local filter args
    if [ "$1" = P ]; then
        filter='type mgt subtype probe-req'; args="-xx -s 512"
    else
        # 128: the Pager's radiotap header is ~60 bytes; at 64 the 802.11
        # header is cut off and tcpdump prints no addresses
        filter='type data and dir tods'; args="-s 128"
    fi
    {
        # shellcheck disable=SC2086
        tcpdump -i "$IFACE" -l -n -e -tt $args "$filter" 2>>"$RUN/capture.err" &
        echo $! > "$STATE/tcpdump.$1"
        wait
    } | awk -v MODE="$1" -f "$DIR/pulse_join.awk" > "$FEED" &
}

bt_loop() {   # blue5 keeps scanning on its own; ask it every BT_POLL s who it heard
    while :; do
        echo "@ $(date +%s)"
        # shellcheck disable=SC2086
        blue5ctl fetch -n 0 -g "$BT_POLL" ${BT_MIN_RSSI:+-m "$BT_MIN_RSSI"} 2>/dev/null
        sleep "$BT_POLL" </dev/null >/dev/null 2>&1
    done
}

capture_bt() {
    { bt_loop & echo $! > "$STATE/tcpdump.B"; wait; } \
        | awk -v MODE=B -f "$DIR/pulse_join.awk" > "$FEED" &
}

start_all() {
    mkdir -p "$STATE"
    [ -n "$FINE_RES" ] && mkdir -p "$RUN/fine"
    rm -f "$FEED"
    mkfifo "$FEED"
    awk -v SALT="$SALT" -v BUCKET="$BUCKET" -v PRESENCE="$RUN/presence.csv" \
        -v DEVICES="$RUN/devices.tsv" -v HIST="$RUN/hist.csv" -v HIST_RES="$HIST_RES" \
        -v FINE="${FINE_RES:+$RUN/fine}" -v FINE_RES="$FINE_RES" \
        -v LIVE="${WWW:+$WWW/live.json}" -v OUI="$OUI" -v IDENT="$IDENT" \
        -v BTCO="$BTCO" -v BTUUID="$BTUUID" \
        -f "$DIR/pulse_parse.awk" < "$FEED" >> "$RUN/buckets.csv" &
    PARSE_PID=$!
    exec 3> "$FEED"           # hold the FIFO open so a capture restart isn't EOF
    capture P; PROBE_PID=$!
    if [ "$DATA_FRAMES" = 1 ]; then capture D; DATA_PID=$!; fi
    if [ "$BT" = 1 ]; then capture_bt; BT_PID=$!; fi
}

stop_all() {
    local t
    for t in P D B; do
        [ -f "$STATE/tcpdump.$t" ] && kill "$(cat "$STATE/tcpdump.$t")" 2>/dev/null
        rm -f "$STATE/tcpdump.$t"
    done
    for t in $PROBE_PID $DATA_PID $BT_PID; do wait "$t" 2>/dev/null; done
    exec 3>&-                 # last writer gone: parser sees EOF, flushes
    [ -n "$PARSE_PID" ] && wait "$PARSE_PID" 2>/dev/null
    rm -f "$FEED"
}

alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }

finish() {
    stop_all
    log "stopped,$1"
    write_status false
    report "$RUN"
    rm -f "$PIDFILE"
    exit 0
}

trap 'finish signal' TERM INT HUP

echo $$ > "$PIDFILE"
log "started"
start_all
write_status true

while :; do
    sleep 60 &
    wait $!
    now=$(date +%s)
    batt=""
    command -v BATTERY_PERCENT >/dev/null 2>&1 && batt=$(BATTERY_PERCENT 2>/dev/null)
    case "$batt" in ''|*[!0-9]*) batt="" ;; esac

    if ! alive "$PARSE_PID"; then
        log "parser_restart"
        stop_all; start_all
    elif ! alive "$PROBE_PID"; then
        log "capture_restart"     # interface gone (PineAP restart?); retry each minute
        capture P; PROBE_PID=$!
    else
        echo "$now,$batt" >> "$RUN/heartbeat.csv"
    fi
    if [ "$DATA_FRAMES" = 1 ] && ! alive "$DATA_PID"; then
        capture D; DATA_PID=$!
    fi
    if [ "$BT" = 1 ] && ! alive "$BT_PID"; then
        log "bt_restart"
        capture_bt; BT_PID=$!
    fi
    write_status true

    [ "$END" -gt 0 ] && [ "$now" -ge "$END" ] && finish duration
    [ -n "$batt" ] && [ "$batt" -le "$BATTERY_FLOOR" ] && finish battery
done
