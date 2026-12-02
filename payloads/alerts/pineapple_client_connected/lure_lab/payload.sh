#!/bin/bash
# Title: Lure Lab catch log
# Description: Logs which SSID lured each client, for the Lure Lab leaderboard
# Author: 0x8R41NR07
# Version: 0.1
#
# Runs on every pineapple_client_connected alert. One line per catch in
# /root/loot/lurelab/live.tsv: epoch, client MAC (12 hex), SSID it joined.
# The Lure Lab screen (user/interception/lure_lab) reads it live.

BUZZ=1                    # 1 = short vibration on every catch

LOOT=/root/loot/lurelab
mkdir -p "$LOOT"
mac=$(printf '%s' "$_ALERT_CLIENT_CONNECTED_CLIENT_MAC_ADDRESS" | tr -d ':-' | tr 'A-F' 'a-f')
ssid=$(printf '%s' "$_ALERT_CLIENT_CONNECTED_SSID" | tr '\t\r\n' '   ')
[ -n "$mac" ] && [ -n "$ssid" ] || exit 0
printf '%s\t%s\t%s\n' "$(date +%s)" "$mac" "$ssid" >> "$LOOT/live.tsv"
[ "$BUZZ" = 1 ] && VIBRATE >/dev/null 2>&1
exit 0
