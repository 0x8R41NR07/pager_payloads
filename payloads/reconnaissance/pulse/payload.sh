#!/bin/bash
# Title: Pulse
# Description: Pattern-of-life profiler with a live dashboard. Leave it running for hours or days; it counts and names the Wi-Fi and Bluetooth devices nearby, shows their signal live in your browser, and reports when a site is busy, when it empties, and when people arrive and leave.
# Author: brainrot
# Version: 0.3
# Category: reconnaissance

# ============================================================================
# CONFIGURATION
# ============================================================================
IFACE="wlan1mon"          # monitor interface managed by PineAP
BUCKET=900                # seconds per counting slot
HIST_RES=300              # seconds per time-machine column (views of 3 h and longer)
FINE_RES=60               # seconds per column for the 15 min-1 h views (empty = off)
BATTERY_FLOOR=10          # stop the run at this battery percentage
IDENT=1                   # 1 = keep MACs and device names; 0 = counts and vendors only
DATA_FRAMES=1             # 1 = also watch connected clients (data frames)
BT=1                      # 1 = also count Bluetooth devices (reads the Pager's blue5 scanner)
BT_POLL=10                # seconds between Bluetooth polls
BT_MIN_RSSI=-90           # ignore Bluetooth devices weaker than this (dBm; empty = keep all)
WEB=1                     # 1 = serve the dashboard while running
WEB_IP="172.16.52.1"      # only listen on the Pager's own management network
WEB_PORT=8052
LOOT="/root/loot/pulse"

PIDFILE=/tmp/pulse.pid
WWW=/tmp/pulse/www               # RAM; history files are linked in from the run
SETTINGS="$LOOT/settings.conf"   # remembers the UTC offset between runs
URL="http://$WEB_IP:$WEB_PORT/"

# Firmware 2.1 starts payloads without an exported PATH: bash falls back to its
# own default, but children (setsid, nohup) then only search /bin:/usr/bin.
export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

mkdir -p "$LOOT"
echo "$(date +%s) 0=$0 src=${BASH_SOURCE[0]} pwd=$PWD home=$PAYLOAD_HOME" >> "$LOOT/launch.log"

# The Pager doesn't always run payload.sh from its own folder, so $0 can't be
# trusted alone: take the first candidate that holds Pulse's helper files.
DIR=""
for d in "$(dirname "${BASH_SOURCE[0]}")" "$(dirname "$0")" "$PAYLOAD_HOME" \
         /root/payloads/user/reconnaissance/pulse /mmc/root/payloads/user/reconnaissance/pulse; do
    if [ -n "$d" ] && [ -f "$d/pulse_report.awk" ]; then DIR=$(cd "$d" && pwd); break; fi
done
if [ -z "$DIR" ]; then
    ERROR_DIALOG "Pulse files not found; reinstall to /root/payloads/user/reconnaissance/pulse"
    exit 1
fi

# UTC offset: the Pager's own zone (date +%z, e.g. +0100) wins when it has one,
# because it follows summer/winter time; an offset saved in summer would be an
# hour off in winter. The saved choice only fills in when the Pager says UTC.
PAGER_TZ=$(date +%z 2>/dev/null | awk '/^[+-][0-9][0-9][0-9][0-9]$/ { h = substr($0, 2, 2) + substr($0, 4, 2) / 60; print (substr($0, 1, 1) == "-" ? -h : h) }')
TZ_HOURS=0
[ -f "$SETTINGS" ] && . "$SETTINGS"
[ -n "$PAGER_TZ" ] && [ "$PAGER_TZ" != 0 ] && TZ_HOURS=$PAGER_TZ

running() { [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; }
# The web server is found by its command line and port, not a saved pid:
# setsid may fork, so $! isn't always the server's pid.
web_pids() { ps w 2>/dev/null | grep -E "(httpd|uhttpd) -f -p $WEB_IP:$WEB_PORT" | grep -v grep | awk '{print $1}'; }
web_running() { netstat -tln 2>/dev/null | grep -q " $WEB_IP:$WEB_PORT "; }
current_run() { cat "$LOOT/current" 2>/dev/null; }
tzoff() { awk -v h="$TZ_HOURS" 'BEGIN { printf "%d", h * 3600 }'; }
local_time() { awk -v CLOCK="$1" -v TZOFF="$(tzoff)" -f "$DIR/pulse_report.awk"; }
local_now() { local_time "$(date +%s)"; }
cancelled() { [ "$1" = "$DUCKYSCRIPT_CANCELLED" ] || [ "$1" = "$DUCKYSCRIPT_REJECTED" ] || [ "$1" = "$DUCKYSCRIPT_ERROR" ]; }

detach() {   # run "$@" outside this payload's session so it outlives it
    if command -v setsid >/dev/null 2>&1; then
        setsid "$@" </dev/null >/dev/null 2>&1 &
    else
        nohup "$@" </dev/null >/dev/null 2>&1 &
    fi
}

find_oui() {
    local f
    for f in /lib/hak5/oui.txt /rom/lib/hak5/oui.txt; do
        [ -f "$f" ] && { echo "$f"; return; }
    done
}

find_list() {   # blue5's Bluetooth company / service lists
    local f
    for f in "/lib/hak5/$1" "/rom/lib/hak5/$1"; do
        [ -f "$f" ] && { echo "$f"; return; }
    done
}

show_summary() {
    local run=$1
    "$DIR/pulse_capture.sh" report "$run"
    while IFS= read -r line; do
        LOG "$line"
    done < "$run/summary.txt"
    LOG blue "Full report: $run/report.txt"
}

# ============================================================================
# DASHBOARD
# ============================================================================
start_web() {
    local run server i
    run=$(current_run)
    mkdir -p "$WWW"
    cp "$DIR/www/index.html" "$WWW/index.html"
    [ -n "$run" ] && ln -sfn "$run" "$WWW/data"
    web_running && return 0
    if ! ip -4 addr 2>/dev/null | grep -q " $WEB_IP/"; then
        LOG red "Dashboard off: $WEB_IP not on this Pager."
        return 1
    fi

    # exit 127 = applet not found (the Pager's busybox can't --list its applets)
    busybox httpd --help >/dev/null 2>&1
    if [ $? -ne 127 ]; then
        server="busybox httpd"
    elif command -v uhttpd >/dev/null 2>&1; then
        server=$(command -v uhttpd)
    else
        resp=$(CONFIRMATION_DIALOG "Dashboard needs uhttpd (~28KB). Install?")
        if [ "$resp" != "$DUCKYSCRIPT_USER_CONFIRMED" ] || ! { opkg update && opkg install uhttpd; } >/dev/null 2>&1; then
            LOG red "Dashboard off: no web server."
            return 1
        fi
        /etc/init.d/uhttpd stop 2>/dev/null; /etc/init.d/uhttpd disable 2>/dev/null
        server=$(command -v uhttpd || echo /usr/sbin/uhttpd)
    fi
    echo "$(date +%s) starting $server on $WEB_IP:$WEB_PORT" >> "$LOOT/web.log"
    # shellcheck disable=SC2086
    if command -v setsid >/dev/null 2>&1; then
        setsid $server -f -p "$WEB_IP:$WEB_PORT" -h "$WWW" </dev/null >>"$LOOT/web.log" 2>&1 &
    else
        nohup $server -f -p "$WEB_IP:$WEB_PORT" -h "$WWW" </dev/null >>"$LOOT/web.log" 2>&1 &
    fi
    for i in 1 2 3 4 5 6 7 8 9 10; do
        web_running && return 0
        sleep 0.5
    done
    LOG red "Web server failed to start: $(tail -1 "$LOOT/web.log")"
    return 1
}

stop_web() {
    local p
    for p in $(web_pids); do kill "$p" 2>/dev/null; done
}

show_dashboard() {
    start_web || return
    LOG green "Dashboard: $URL"
    PROMPT_QR "$URL" "Join the Pager's network, then scan"
}

# ============================================================================
# START A RUN
# ============================================================================
pick_timezone() {
    local resp
    resp=$(TEXT_PICKER "UTC offset (hours, e.g. -5)" "$TZ_HOURS")
    cancelled $? && exit 1
    if ! echo "$resp" | grep -qE '^[+-]?[0-9]{1,2}(\.(0|5|75))?$'; then
        ERROR_DIALOG "Not an offset: $resp"
        exit 1
    fi
    TZ_HOURS=${resp#+}
    echo "TZ_HOURS=$TZ_HOURS" > "$SETTINGS"
}

check_clock() {
    # Pattern-of-life is useless with a wrong clock, and the Pager may not
    # have synced time (no network, no GPS).
    local resp entered epoch
    resp=$(CONFIRMATION_DIALOG "Local time is $(local_now)?")
    cancelled $? && exit 1
    [ "$resp" = "$DUCKYSCRIPT_USER_CONFIRMED" ] && return

    entered=$(TEXT_PICKER "Local time YYYY-MM-DD HH:MM" "$(local_now)")
    cancelled $? && exit 1
    epoch=$(awk -v TOEPOCH="$entered" -v TZOFF="$(tzoff)" -f "$DIR/pulse_report.awk")
    if [ -z "$epoch" ]; then
        ERROR_DIALOG "Bad time: $entered"
        exit 1
    fi
    # A correction of almost exactly N hours is usually a wrong UTC offset,
    # not a wrong clock: changing the clock would shift every timestamp.
    local hours_off
    hours_off=$(awk -v d="$(( epoch - $(date +%s) ))" 'BEGIN { a = d < 0 ? -d : d; h = int(a / 3600 + 0.5); if (h >= 1 && (a - h * 3600 < 180 && h * 3600 - a < 180)) print (d < 0 ? "-" : "+") h }')
    if [ -n "$hours_off" ]; then
        resp=$(CONFIRMATION_DIALOG "That moves the clock ${hours_off} h. Usually that means the UTC offset is wrong. Change the clock anyway?")
        cancelled $? && exit 1
        if [ "$resp" != "$DUCKYSCRIPT_USER_CONFIRMED" ]; then
            ERROR_DIALOG "Clock unchanged. Run Pulse again and fix the UTC offset."
            exit 1
        fi
    fi
    date -s "@$epoch" >/dev/null 2>&1 || { ERROR_DIALOG "Could not set clock"; exit 1; }
    LOG "Clock set to $(local_now)"
}

pick_duration() {
    local resp
    resp=$(LIST_PICKER "Run for" "Until stopped" "8 hours" "24 hours" "3 days" "7 days" "24 hours")
    cancelled $? && exit 1
    case "$resp" in
        "8 hours")  echo 28800 ;;
        "24 hours") echo 86400 ;;
        "3 days")   echo 259200 ;;
        "7 days")   echo 604800 ;;
        *)          echo 0 ;;
    esac
}

start_run() {
    if [ ! -d "/sys/class/net/$IFACE" ]; then
        ERROR_DIALOG "$IFACE not found. Is PineAP running?"
        exit 1
    fi
    if ! command -v tcpdump >/dev/null 2>&1; then
        ERROR_DIALOG "tcpdump missing (opkg install tcpdump)"
        exit 1
    fi

    if [ "$BT" = 1 ] && ! blue5ctl ping >/dev/null 2>&1; then
        LOG red "Bluetooth off: blue5 isn't running (Settings > Bluetooth)."
        BT=0
    fi

    pick_timezone
    check_clock
    local secs end run stamp www=""
    secs=$(pick_duration) || exit 1
    end=0
    [ "$secs" -gt 0 ] && end=$(( $(date +%s) + secs ))

    stamp=$(local_now | tr -d ': -' | cut -c1-12)
    if [ ${#stamp} -ne 12 ]; then
        ERROR_DIALOG "Could not read the time (awk failed)"
        exit 1
    fi
    run="$LOOT/run-$stamp"
    mkdir -p "$run"
    if [ "$WEB" = 1 ]; then
        www=$WWW
        mkdir -p "$WWW"
        rm -f "$WWW/live.json" "$WWW/status.json"
    fi
    cat > "$run/run.conf" <<EOF
IFACE=$IFACE
BUCKET=$BUCKET
HIST_RES=$HIST_RES
FINE_RES=$FINE_RES
TZOFF=$(tzoff)
END=$end
BATTERY_FLOOR=$BATTERY_FLOOR
IDENT=$IDENT
DATA_FRAMES=$DATA_FRAMES
OUI=$(find_oui)
WWW=$www
BT=$BT
BT_POLL=$BT_POLL
BT_MIN_RSSI=$BT_MIN_RSSI
BTCO=$(find_list bt_companies.txt)
BTUUID=$(find_list bt_uuids.txt)
EOF
    echo "$run" > "$LOOT/current"

    detach "$DIR/pulse_capture.sh" "$run"
    sleep 3
    if ! running; then
        ERROR_DIALOG "Pulse failed to start; see $run"
        exit 1
    fi
    if [ -s "$run/capture.err" ] && grep -qi 'error\|no such' "$run/capture.err"; then
        LOG red "tcpdump: $(head -1 "$run/capture.err")"
    fi
    LOG green "Pulse running in the background."
    [ "$end" -gt 0 ] && LOG "Ends $(local_time "$end") or at ${BATTERY_FLOOR}% battery."
    [ "$end" -eq 0 ] && LOG "Runs until stopped or ${BATTERY_FLOOR}% battery."
    LOG "Run Pulse again for status or to stop."
    LOG "Counts only what PineAP's channel hopping sees."
    [ "$BT" = 1 ] && LOG "Bluetooth: devices stronger than ${BT_MIN_RSSI:-any} dBm."
    if [ "$WEB" = 1 ]; then
        show_dashboard       # start_web points data/ at this run
    fi
}

# ============================================================================
# MAIN
# ============================================================================
if running; then
    resp=$(LIST_PICKER "Pulse is running" "Status" "Show dashboard" "Stop + report" "Leave running" "Status")
    cancelled $? && exit 0
    case "$resp" in
        "Status")
            show_summary "$(current_run)"
            web_running && LOG "Dashboard: $URL"
            ;;
        "Show dashboard")
            show_dashboard
            ;;
        "Stop + report")
            kill "$(cat "$PIDFILE")"
            id=$(START_SPINNER "Stopping")
            for _ in $(seq 1 20); do
                [ -f "$PIDFILE" ] || break
                sleep 1
            done
            STOP_SPINNER "$id"
            running && LOG red "Daemon still running; try again."
            LOG "Run stopped."
            show_summary "$(current_run)"
            web_running && LOG "Dashboard still up for review: $URL"
            ;;
    esac
    exit 0
fi

items=("Start new run")
if [ -n "$(current_run)" ] && [ -d "$(current_run)" ]; then
    items+=("Report last run")
    if web_running; then items+=("Turn dashboard off"); else items+=("Show dashboard"); fi
fi
items+=("Exit")
resp=$(LIST_PICKER "Pulse" "${items[@]}" "Start new run")
cancelled $? && exit 0
case "$resp" in
    "Start new run")      start_run ;;
    "Report last run")    show_summary "$(current_run)" ;;
    "Show dashboard")     show_dashboard ;;
    "Turn dashboard off") stop_web; LOG "Dashboard off." ;;
esac
