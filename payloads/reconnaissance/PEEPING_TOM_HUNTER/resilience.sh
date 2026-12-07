#!/bin/bash
# PEEPING TOM HUNTER - Resilience test (AUTHORIZED / OWN cameras ONLY).
#
#   resilience.sh <mac> <loot_dir> [seconds]
#
# Checks whether ONE wireless camera YOU OWN fails safe under a deauth: does it
# drop off its access point, and how long does it take to recover? This TRANSMITS
# deauthentication frames at a single target for a bounded window, then restores
# the radio. It is a resilience check for your own device - not a tool for other
# people's cameras, and never a way to keep a camera offline.
#
# The camera must be a client on an AP that Recon has seen (so we can find the
# BSSID to target). Bluetooth cameras are not deauthable this way and are refused.
#
# Reads the target's channel/vendor from <loot_dir>/cameras_found.tsv and the
# camera's access point from a read-only copy of recon.db (the handshake it
# completed). Locks Recon to the target channel, deauths for <seconds> (default
# 10, capped 30), then listens for recovery. Restores channel hopping on exit.
#
# Writes <loot_dir>/resilience.kv  (key<TAB>value, for the screen / log).
#
# Off-device test hooks:
#   RESIL_DRY=1     do everything but TRANSMIT (no PINEAPPLE_DEAUTH_CLIENT, no lock)
#   RESIL_SRC=cmd   presence source: a command emitting frame lines (skips tcpdump)
#   RESIL_ONESHOT=1 one pass through the deauth + recovery loops (deterministic tests)
#   RECOV_MAX=N     seconds to wait for recovery (default 30)
#
# Authorized / own-premises use only.
set -u
export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

MAC_RAW="${1:?usage: resilience.sh <mac> <loot_dir> [seconds]}"
LOOT="${2:?usage: resilience.sh <mac> <loot_dir> [seconds]}"
SECS="${3:-10}"
RECONDB="${RECONDB:-/root/recon/recon.db}"
IFACE="${PTH_IFACE:-wlan1mon}"
RECOV_MAX="${RECOV_MAX:-30}"
mkdir -p "$LOOT"
KV="$LOOT/resilience.kv"

# bound the deauth window: never less than 1s, never more than 30s.
case "$SECS" in ''|*[!0-9]*) SECS=10 ;; esac
[ "$SECS" -lt 1 ]  && SECS=1
[ "$SECS" -gt 30 ] && SECS=30

MAC=$(printf '%s' "$MAC_RAW" | tr 'A-F' 'a-f' | tr -cd '0-9a-f:')
MACNC=$(printf '%s' "$MAC" | tr -d ':')

writekv() {   # append one key<TAB>value
    printf '%s\t%s\n' "$1" "$2" >> "$KV"
}

# ---- target facts from the last sweep -------------------------------------
KIND=wifi; VENDOR=""; CHAN=""
FOUND="$LOOT/cameras_found.tsv"
if [ -f "$FOUND" ]; then
    row=$(awk -F'\t' -v m="$MAC" 'tolower($2)==m{print; exit}' "$FOUND")
    if [ -n "$row" ]; then
        KIND=$(printf '%s' "$row" | cut -f1)
        VENDOR=$(printf '%s' "$row" | cut -f3)
        CHAN=$(printf '%s' "$row" | cut -f7)
    fi
fi
[ -n "$VENDOR" ] || VENDOR="camera"

: > "$KV"
writekv target "$MAC"
writekv vendor "$VENDOR"

# Bluetooth cameras can't be deauthed - refuse cleanly.
if [ "$KIND" = bt ]; then
    writekv mode "n/a"
    writekv note "Bluetooth target - deauth resilience does not apply (Wi-Fi only)."
    echo "Resilience applies to Wi-Fi cameras only; $MAC is Bluetooth."
    exit 0
fi

# ---- resolve the camera's access point from recon.db (the AP it handshook) -
resolve_ap() {
    [ -f "$RECONDB" ] && command -v sqlite3 >/dev/null 2>&1 || return 1
    local db="$LOOT/.resil.copy.db" b
    cp "$RECONDB" "$db" 2>/dev/null || return 1
    b=$(sqlite3 "$db" "SELECT lower(trim(ap.mac)) FROM handshake h
        JOIN wifi_device sta ON sta.hash=h.stahash
        JOIN wifi_device ap  ON ap.hash=h.aphash
        WHERE lower(trim(sta.mac))='$MAC' AND ap.mac IS NOT NULL
        ORDER BY h.time DESC LIMIT 1;" 2>/dev/null)
    rm -f "$db"
    b=$(printf '%s' "$b" | tr -cd '0-9a-f')
    [ -n "$b" ] && { printf '%s' "$b"; return 0; }
    return 1
}
AP=$(resolve_ap || true)
if [ -z "$AP" ] && [ "${RESIL_DRY:-0}" != 1 ]; then
    writekv mode "LIVE"
    writekv ap "-"
    writekv note "Couldn't find this camera's access point in recon.db. Make sure it's associated and sweep again, then retry."
    echo "No access point on record for $MAC - can't target the deauth. Sweep again while the camera is associated."
    exit 0
fi
AP_COLON=$(printf '%s' "$AP" | sed 's/../&:/g; s/:$//')
writekv ap "${AP_COLON:--}"
writekv channel "${CHAN:-?}"
writekv secs "$SECS"

# ---- channel lock (restore hopping on exit) -------------------------------
LOCKED=0
unlock() { [ "$LOCKED" = 1 ] || return 0; PINEAPPLE_EXAMINE_RESET >/dev/null 2>&1; PINEAPPLE_HOPPING_START >/dev/null 2>&1; LOCKED=0; }
trap 'unlock' EXIT
trap 'unlock; exit 130' INT TERM

if [ "${RESIL_DRY:-0}" != 1 ] && [ -n "$CHAN" ] && [ "$CHAN" != "?" ]; then
    if command -v PINEAPPLE_EXAMINE_CHANNEL >/dev/null 2>&1 && PINEAPPLE_EXAMINE_CHANNEL "$CHAN" >/dev/null 2>&1; then
        LOCKED=1
    fi
fi

# ---- is the target currently on the air? (frame count in a short listen) --
present() {   # <secs> -> integer frame count
    local s="${1:-3}" out
    if [ -n "${RESIL_SRC:-}" ]; then out=$($RESIL_SRC 2>/dev/null)
    else out=$(timeout "$s" tcpdump -i "$IFACE" -e -nn "ether host $MAC" 2>/dev/null); fi
    printf '%s\n' "$out" | tr 'A-F' 'a-f' | tr -d ':-' | grep -c "$MACNC"
}

# ---- bounded deauth burst -------------------------------------------------
SENT=0
deauth_for() {   # <seconds>
    local secs="$1" t=0
    while [ "$t" -lt "$secs" ]; do
        if [ "${RESIL_DRY:-0}" != 1 ] && command -v PINEAPPLE_DEAUTH_CLIENT >/dev/null 2>&1; then
            PINEAPPLE_DEAUTH_CLIENT "$AP_COLON" "$MAC" "${CHAN}" >/dev/null 2>&1
        fi
        SENT=$((SENT+1))
        [ "${RESIL_ONESHOT:-0}" = 1 ] && break
        sleep 1; t=$((t+1))
    done
}

# ---- recovery wait --------------------------------------------------------
recovery() {   # prints seconds-to-recover; rc 0 if recovered, 1 if not
    local t=0 step=2
    while [ "$t" -lt "$RECOV_MAX" ]; do
        [ "$(present 1)" -gt 0 ] && { printf '%s' "$t"; return 0; }
        [ "${RESIL_ONESHOT:-0}" = 1 ] && { printf '%s' "$t"; return 1; }
        sleep "$step"; t=$((t+step))
    done
    printf '%s' "$RECOV_MAX"; return 1
}

MODE="LIVE"; [ "${RESIL_DRY:-0}" = 1 ] && MODE="DRY"
writekv mode "$MODE"

echo "Baseline: listening for $MAC ..."
BEFORE=$(present 3)
writekv present_before "$([ "${BEFORE:-0}" -gt 0 ] && echo 1 || echo 0)"

echo "Deauthing $MAC (via AP ${AP_COLON:-?}) for ${SECS}s ..."
deauth_for "$SECS"
writekv sent "$SENT"

AFTER=$(present 2)
if [ "${BEFORE:-0}" -gt 0 ] && [ "${AFTER:-0}" -eq 0 ]; then
    DROPPED=yes
elif [ "${BEFORE:-0}" -gt 0 ] && [ "${AFTER:-0}" -gt 0 ]; then
    DROPPED=no
else
    DROPPED=unknown
fi
writekv dropped "$DROPPED"

REC_S=$(recovery); REC_RC=$?
if [ "$REC_RC" -eq 0 ]; then writekv recovered yes; else writekv recovered no; fi
writekv recovery_s "$REC_S"

# ---- human summary --------------------------------------------------------
case "$DROPPED" in
    yes)     echo "Camera DROPPED under deauth." ;;
    no)      echo "Camera SHRUGGED IT OFF (stayed on the air) - good resilience, or management-frame protection (PMF)." ;;
    unknown) echo "Couldn't confirm a baseline (camera wasn't heard before the test)." ;;
esac
if [ "$DROPPED" = yes ]; then
    if [ "$REC_RC" -eq 0 ]; then echo "Recovered in ~${REC_S}s after the deauth stopped."
    else echo "Did not recover within ${RECOV_MAX}s (check it manually)."; fi
fi
echo "Note: whether the camera ALERTED you is visible in its own app, not over the air."
exit 0
