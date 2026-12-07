#!/bin/bash
# Title: PEEPING TOM HUNTER
# Description: Passively finds nearby wireless security cameras over Wi-Fi and Bluetooth — the hidden-camera-in-a-hotel-room sweep. Reads the recon database and a passive Bluetooth scan, fingerprints cameras by vendor OUI, SSID and BLE signature, and opens a phone-friendly dashboard to list them and walk you to the strongest one. Transmits nothing.
# Author: 0x8R41NR07
# Version: 0.1
# Category: reconnaissance
#
# Passive / receive-only detector. (A separate, confirm-gated Resilience mode that
# deauths your OWN cameras to test their recovery is planned — not in this build.)
# Authorized / own-premises use only.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

# ---------------------------------------------------------------------------
# Locate this payload's own folder (the Pager doesn't always run us from it).
# ---------------------------------------------------------------------------
DIR=""
for d in "$(dirname "${BASH_SOURCE[0]}")" "$(dirname "$0")" "$PAYLOAD_HOME" \
         /root/payloads/user/reconnaissance/PEEPING_TOM_HUNTER \
         /mmc/root/payloads/user/reconnaissance/PEEPING_TOM_HUNTER; do
    if [ -n "$d" ] && [ -f "$d/peepingtomhunter.sh" ]; then DIR=$(cd "$d" && pwd); break; fi
done
if [ -z "$DIR" ]; then
    ERROR_DIALOG "PEEPING TOM HUNTER files not found; reinstall to /root/payloads/user/reconnaissance/PEEPING_TOM_HUNTER"
    exit 1
fi
ENGINE="$DIR/peepingtomhunter.sh"
CAMERAS="$DIR/cameras.tsv"
UI="$DIR/bin/peepingtomhunter-ui"
SAMP="$DIR/locate.sh"
RADAR="$DIR/radar.sh"
RESIL="$DIR/resilience.sh"
SPLASH="$DIR/bin/splash.raw"; [ -f "$SPLASH" ] || SPLASH=""

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
RECONDB="/root/recon/recon.db"
LOOT="/root/loot/peepingtomhunter"
WWW="/tmp/pth/www"                 # served from RAM
WEB_IP="172.16.52.1"               # Pager's USB/management address (the usual one)
WEB_PORT=8053
URL="http://$WEB_IP:$WEB_PORT/"
mkdir -p "$LOOT" "$WWW"

# every non-loopback IPv4 the Pager currently has (a phone must be on one of these)
web_urls() { ip -4 addr show 2>/dev/null | awk '/inet /{split($2,a,"/"); if(a[1]!="127.0.0.1") print "http://"a[1]":'"$WEB_PORT"'/"}'; }

cancelled() { [ "$1" = "$DUCKYSCRIPT_CANCELLED" ] || [ "$1" = "$DUCKYSCRIPT_REJECTED" ] || [ "$1" = "$DUCKYSCRIPT_ERROR" ]; }
detach() {
    if command -v setsid >/dev/null 2>&1; then setsid "$@" </dev/null >/dev/null 2>&1 &
    else nohup "$@" </dev/null >/dev/null 2>&1 & fi
}
web_pids()    { ps w 2>/dev/null | grep -E "(httpd|uhttpd) -f -p ($WEB_IP:)?$WEB_PORT( |\$)" | grep -v grep | awk '{print $1}'; }
web_running() { netstat -tln 2>/dev/null | grep -qE "[:.]$WEB_PORT[[:space:]]"; }
stop_web()    { local p; for p in $(web_pids); do kill "$p" 2>/dev/null; done; }

# ---------------------------------------------------------------------------
# One passive sweep: engine reads recon.db (+ blue5 if up) -> cameras_found.tsv.
# Then publish it to the web root as found.tsv (what the UI polls).
# ---------------------------------------------------------------------------
sweep() {
    local bt=0
    timeout 3 blue5ctl ping >/dev/null 2>&1 && bt=1
    LENS_BT="$bt" bash "$ENGINE" "$RECONDB" "$LOOT" "$CAMERAS" >/dev/null 2>&1
    cp "$LOOT/cameras_found.tsv" "$WWW/found.tsv" 2>/dev/null
    cp "$LOOT/summary.kv"       "$WWW/summary.kv" 2>/dev/null
    LAST_BT=$bt
}
summ() { awk -F'\t' -v k="$1" '$1==k{print $2; exit}' "$LOOT/summary.kv" 2>/dev/null; }

report() {
    local t s w b
    t=$(summ total); s=$(summ strong); w=$(summ wifi); b=$(summ bt)
    if [ "${t:-0}" -eq 0 ]; then
        LOG "No cameras detected yet."
        LOG "Let recon scan the area a little longer, then sweep again."
    else
        LOG green "$t camera candidate(s): $s strong."
        LOG "Wi-Fi $w   Bluetooth $b"
        [ "$LAST_BT" = 0 ] && LOG "Bluetooth skipped (blue5 not running: Settings > Bluetooth)."
    fi
}

# ---------------------------------------------------------------------------
# Web server (same approach as Pulse: busybox httpd, else uhttpd).
# ---------------------------------------------------------------------------
start_web() {
    local server
    cp "$DIR/www/index.html" "$WWW/index.html"
    web_running && return 0
    busybox httpd --help >/dev/null 2>&1
    if [ $? -ne 127 ]; then server="busybox httpd"
    elif command -v uhttpd >/dev/null 2>&1; then server=$(command -v uhttpd)
    else
        resp=$(CONFIRMATION_DIALOG "Dashboard needs uhttpd (~28KB). Install?")
        if [ "$resp" != "$DUCKYSCRIPT_USER_CONFIRMED" ] || ! { opkg update && opkg install uhttpd; } >/dev/null 2>&1; then
            LOG red "Dashboard off: no web server."; return 1
        fi
        /etc/init.d/uhttpd stop 2>/dev/null; /etc/init.d/uhttpd disable 2>/dev/null
        server=$(command -v uhttpd || echo /usr/sbin/uhttpd)
    fi
    # shellcheck disable=SC2086
    # bind ALL interfaces (USB, a management AP, or a hotspot-client IP), not just
    # 172.16.52.1 — a phone in the field reaches the Pager on a different address.
    if command -v setsid >/dev/null 2>&1; then
        setsid $server -f -p "$WEB_PORT" -h "$WWW" </dev/null >>"$LOOT/web.log" 2>&1 &
    else
        nohup $server -f -p "$WEB_PORT" -h "$WWW" </dev/null >>"$LOOT/web.log" 2>&1 &
    fi
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do web_running && return 0; sleep 0.5; done
    LOG red "Web server failed: $(tail -1 "$LOOT/web.log" 2>/dev/null)"; return 1
}
show_dashboard() {
    start_web || return
    start_radar
    local urls u qr
    urls=$(web_urls)
    for u in $urls; do LOG green "Dashboard: $u"; done
    # Prefer a non-USB address for the QR (a phone can't route to 172.16.52.1).
    qr=$(printf '%s\n' $urls | grep -v "$WEB_IP" | head -1)
    [ -n "$qr" ] || qr=$(printf '%s\n' $urls | head -1)
    [ -n "$qr" ] && PROMPT_QR "$qr" "Phone must be on this Pager's Wi-Fi"
    # If the only address is the USB link, a phone has no route — say so plainly.
    if [ "$(printf '%s\n' $urls)" = "$URL" ]; then
        LOG "Only the USB address is up ($WEB_IP)."
        LOG "Open that on the USB-connected computer, OR enable the Pager's"
        LOG "management Wi-Fi (Settings) and join it with your phone, then reload."
    fi
}

# ---------------------------------------------------------------------------
# Locate sampler (writes locate.json to the web root + locate.val for the panel)
# ---------------------------------------------------------------------------
stop_locate() {
    [ -f "$LOOT/locate.pid" ] && kill "$(cat "$LOOT/locate.pid")" 2>/dev/null
    touch "$LOOT/locate.stop" 2>/dev/null
    rm -f "$LOOT/locate.pid" 2>/dev/null
}
start_locate() {   # <mac>
    stop_locate
    rm -f "$LOOT/locate.stop" "$LOOT/locate.val" "$WWW/locate.json"
    detach bash "$SAMP" "$1" "$LOOT" "$WWW"
}

# Live radar refresher: keeps radar.json fresh for the dashboard's overview view.
stop_radar() {
    [ -f "$LOOT/radar.pid" ] && kill "$(cat "$LOOT/radar.pid")" 2>/dev/null
    touch "$LOOT/radar.stop" 2>/dev/null
    rm -f "$LOOT/radar.pid" 2>/dev/null
}
start_radar() {
    [ -x "$RADAR" ] || return 0
    stop_radar
    rm -f "$LOOT/radar.stop"
    RECONDB="$RECONDB" detach bash "$RADAR" "$LOOT" "$WWW"
}

# ---------------------------------------------------------------------------
# Native panel screen (full-screen camera list + live locate meter)
# ---------------------------------------------------------------------------
scr_taken=0
scr_release() { [ "$scr_taken" = 1 ] && UI_RELEASE >/dev/null 2>&1; scr_taken=0; }
trap 'scr_release; stop_locate; stop_radar' EXIT
trap 'scr_release; stop_locate; stop_radar; exit 0' INT TERM
play_splash() {   # show the splash on the panel before anything else (if present)
    [ -n "$SPLASH" ] && [ -x "$UI" ] || return 0
    UI_TAKEOVER >/dev/null 2>&1 || return 0
    scr_taken=1
    "$UI" "$LOOT/cameras_found.tsv" "$LOOT/locate.val" 0 0 9 "$SPLASH" 0 2>>"$LOOT/ui.log"
    scr_release
}
open_screen() {   # <view> <sel>
    [ -x "$UI" ] || { ERROR_DIALOG "Screen not built; reinstall PEEPING TOM HUNTER."; return 1; }
    if ! UI_TAKEOVER >/dev/null 2>&1; then ERROR_DIALOG "Couldn't take over the screen."; return 1; fi
    scr_taken=1
    "$UI" "$LOOT/cameras_found.tsv" "$LOOT/locate.val" 0 0 "${1:-0}" "$SPLASH" "${2:-0}" 2>>"$LOOT/ui.log"
    scr_release
}
locate_flow() {
    [ -s "$LOOT/cameras_found.tsv" ] || { LOG "No cameras to locate yet \x2d sweep first."; return; }
    local kind mac vendor conf sigs band chan signal name ev
    local items=() macs=() n=0
    while IFS=$'\t' read -r kind mac vendor conf sigs band chan signal name ev; do
        [ -n "$mac" ] || continue
        items+=("${vendor:-camera}  ${signal}  $mac"); macs+=("$mac"); n=$((n+1))
    done < "$LOOT/cameras_found.tsv"
    [ "$n" -gt 0 ] || { LOG "No cameras to locate."; return; }
    local pick; pick=$(LIST_PICKER "Locate which camera?" "${items[@]}")
    cancelled $? && return
    local i idx=-1
    for i in $(seq 0 $((n-1))); do [ "${items[$i]}" = "$pick" ] && { idx=$i; break; }; done
    [ "$idx" -lt 0 ] && return
    LOG "Locating ${macs[$idx]} \x2d walk until it reads WARMER."
    start_locate "${macs[$idx]}"
    open_screen 1 "$idx"
    stop_locate
    LOG "Locate stopped."
}

# ---------------------------------------------------------------------------
# Resilience test - AUTHORIZED / OWN cameras only. Double-confirmed, bounded,
# single target. TRANSMITS deauth to check your own camera fails safe.
# ---------------------------------------------------------------------------
resilience_flow() {
    [ -x "$RESIL" ] || { ERROR_DIALOG "Resilience test not installed; reinstall PEEPING TOM HUNTER."; return; }
    [ -s "$LOOT/cameras_found.tsv" ] || { LOG "No cameras found yet \x2d sweep first."; return; }

    # Gate 1: authorization + what it does.
    local r
    r=$(CONFIRMATION_DIALOG "RESILIENCE TEST transmits deauth frames at ONE camera to check it fails safe. Use ONLY on a camera you OWN or are authorized to test. Continue?")
    cancelled $? && return
    [ "$r" = "$DUCKYSCRIPT_USER_CONFIRMED" ] || { LOG "Resilience cancelled."; return; }

    # Pick the target (Wi-Fi only).
    local kind mac vendor conf sigs band chan signal name ev
    local items=() macs=() n=0
    while IFS=$'\t' read -r kind mac vendor conf sigs band chan signal name ev; do
        [ -n "$mac" ] || continue
        [ "$kind" = wifi ] || continue
        items+=("${vendor:-camera}  ${signal}  $mac"); macs+=("$mac"); n=$((n+1))
    done < "$LOOT/cameras_found.tsv"
    [ "$n" -gt 0 ] || { LOG "No Wi-Fi cameras to test (Bluetooth can't be deauthed)."; return; }

    local pick; pick=$(LIST_PICKER "Test which camera? (OWN only)" "${items[@]}")
    cancelled $? && return
    local i idx=-1
    for i in $(seq 0 $((n-1))); do [ "${items[$i]}" = "$pick" ] && { idx=$i; break; }; done
    [ "$idx" -lt 0 ] && return

    # Gate 2: name the exact target.
    r=$(CONFIRMATION_DIALOG "Deauth ${macs[$idx]} for ~10s to test ITS recovery? Only if this is your own / authorized camera.")
    cancelled $? && return
    [ "$r" = "$DUCKYSCRIPT_USER_CONFIRMED" ] || { LOG "Resilience cancelled."; return; }

    stop_locate
    local sid; sid=$(START_SPINNER "Testing ${macs[$idx]} resilience")
    RECONDB="$RECONDB" bash "$RESIL" "${macs[$idx]}" "$LOOT" 10 2>&1 | while IFS= read -r line; do LOG "$line"; done
    STOP_SPINNER "$sid" 2>/dev/null
    [ -f "$LOOT/resilience.kv" ] && LOG green "Resilience result saved."
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [ ! -f "$RECONDB" ]; then
    ERROR_DIALOG "recon.db not found. Start Recon (PineAP) so it can scan, then run PEEPING TOM HUNTER."
    exit 1
fi

play_splash                          # splash first (if assets/splash.png was added)

# Sweep first; the dashboard addresses are logged after (they depend on which
# networks the Pager is on right now). The QR is only shown when the user picks it.
id=$(START_SPINNER "Sweeping for cameras")
sweep
STOP_SPINNER "$id" 2>/dev/null
report
if start_web >/dev/null 2>&1; then
    for u in $(web_urls); do LOG green "Dashboard: $u"; done
    LOG "Open on a device that's on that network (USB computer, or the Pager's Wi-Fi)."
    start_radar     # live radar overview keeps refreshing while the dashboard is up
fi

while :; do
    resp=$(LIST_PICKER "PEEPING TOM HUNTER" "Camera screen" "Locate a camera" "Resilience test (own cams)" "Show dashboard (QR)" "Sweep again" "Turn dashboard off" "Exit" "Show dashboard (QR)")
    cancelled $? && break
    case "$resp" in
        "Camera screen")
            stop_locate; rm -f "$LOOT/locate.val"
            open_screen 0 0
            ;;
        "Locate a camera")    locate_flow ;;
        "Resilience test (own cams)") resilience_flow ;;
        "Show dashboard (QR)") show_dashboard ;;
        "Sweep again")
            id=$(START_SPINNER "Sweeping")
            sweep
            STOP_SPINNER "$id" 2>/dev/null
            report
            web_running && LOG "Dashboard refreshed: $URL"
            ;;
        "Turn dashboard off") stop_radar; stop_web; LOG "Dashboard off." ;;
        "Exit")
            web_running && LOG "Dashboard still up for review: $URL"
            break ;;
    esac
done
exit 0
