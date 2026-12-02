#!/bin/bash
# Off-device checks for Pulse: parser against known-answer probes (busybox
# awk, like the Pager), and the report against a simulated 3-day run.
# Needs: python3 + scapy, tcpdump, busybox.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
PULSE="$HERE/../../payloads/reconnaissance/pulse"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

python3 "$HERE/gen_probes.py" "$WORK/t.pcap" 2>/dev/null
probes() {
    tcpdump -r "$1" -l -n -e -tt -xx -s 512 'type mgt subtype probe-req' 2>/dev/null \
        | busybox awk -v MODE=P -f "$PULSE/pulse_join.awk"
}
data() {
    tcpdump -r "$1" -l -n -e -tt 'type data and dir tods' 2>/dev/null \
        | busybox awk -v MODE=D -f "$PULSE/pulse_join.awk"
}
got=$(probes "$WORK/t.pcap" | busybox awk -v SALT=1 -f "$PULSE/pulse_parse.awk")
want="1792656000,3,5,1,4,2,1,0,6,0,0,0
1792656900,2,3,1,2,1,0,0,3,0,0,0
1792658700,1,1,1,0,0,0,0,1,0,0,0"
if [ "$got" = "$want" ]; then echo "parser: ok"; else echo "parser: FAIL"; echo "$got"; exit 1; fi

# Devices: WPS device name from a printer's probe, a connected client from
# data frames, vendor from the OUI file, and nothing identifying with IDENT=0
python3 "$HERE/gen_probes.py" "$WORK/w.pcap" wps 2>/dev/null
printf '00:11:22\tAcme IoT Corp\n' > "$WORK/oui.txt"
{ probes "$WORK/w.pcap"; data "$WORK/w.pcap"; } > "$WORK/feed"
busybox awk -v SALT=1 -v OUI="$WORK/oui.txt" -v DEVICES="$WORK/dev.tsv" -v LIVE="$WORK/live.json" \
    -f "$PULSE/pulse_parse.awk" < "$WORK/feed" > /dev/null
want_dev="m001122aabbcc	00:11:22:aa:bb:cc	fixed	Acme IoT Corp	HP-Printer	1792656005
m3a1122334455	3a:11:22:33:44:55	conn			1792656006"
[ "$(cat "$WORK/dev.tsv")" = "$want_dev" ] || { echo "devices: FAIL"; cat "$WORK/dev.tsv"; exit 1; }
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert len(d["devices"]) == 2' "$WORK/live.json" \
    || { echo "live.json: FAIL"; exit 1; }
# 1-minute history: hourly files under fine/, same devices as the 5-minute hist
mkdir -p "$WORK/fine"
busybox awk -v SALT=1 -v HIST="$WORK/hist.csv" -v FINE="$WORK/fine" \
    -f "$PULSE/pulse_parse.awk" < "$WORK/feed" > /dev/null
for f in "$WORK"/fine/*.csv; do h=$(basename "$f" .csv); [ $((h % 3600)) = 0 ] || { echo "fine: FAIL (file $h)"; exit 1; }; done
[ "$(cut -d, -f2 "$WORK"/fine/*.csv | sort -u)" = "$(cut -d, -f2 "$WORK/hist.csv" | sort -u)" ] \
    && awk -F, '$1 % 60 { exit 1 }' "$WORK"/fine/*.csv || { echo "fine: FAIL"; cat "$WORK"/fine/*.csv; exit 1; }
echo "fine history: ok"
busybox awk -v SALT=1 -v IDENT=0 -v DEVICES="$WORK/anon.tsv" -v LIVE="$WORK/anon.json" \
    -f "$PULSE/pulse_parse.awk" < "$WORK/feed" > /dev/null
if grep -qiE '00:11:22|3a:11|printer' "$WORK/anon.tsv" "$WORK/anon.json"; then echo "ident=0: FAIL"; exit 1; fi
echo "devices: ok"

# Bluetooth: `blue5ctl fetch` rows in the Pager's real format, with made-up
# addresses, names and payloads (blue5_fetch.txt) ->
# joiner -> parser: counts, vendor from company ID / service UUID / OUI,
# Apple Continuity type, names; nothing identifying with IDENT=0
printf '004C\tApple, Inc.\n065A\tNIU Technologies\n' > "$WORK/co.txt"
printf 'FE2C\tGoogle LLC\n' > "$WORK/uuid.txt"
printf '00:11:22\tSamsung Electronics\n' > "$WORK/btoui.txt"
busybox awk -v MODE=B -f "$PULSE/pulse_join.awk" "$HERE/blue5_fetch.txt" > "$WORK/btfeed"
got=$(busybox awk -v SALT=1 -v BTCO="$WORK/co.txt" -v BTUUID="$WORK/uuid.txt" -v OUI="$WORK/btoui.txt" \
    -v DEVICES="$WORK/bt.tsv" -f "$PULSE/pulse_parse.awk" < "$WORK/btfeed")
[ "$got" = "1796131800,0,0,0,0,0,0,0,0,0,4,1" ] || { echo "bluetooth counts: FAIL"; echo "$got"; exit 1; }
want_bt="b5a1122334401	5a:11:22:33:44:01	bt	Apple Nearby		1796132400
bda1122334402	da:11:22:33:44:02	bt	NIU Technologies	DEMO SPEAKER	1796132400
b4a1122334403	4a:11:22:33:44:03	bt	Google		1796132400
b001122334404	00:11:22:33:44:04	bt	Samsung Electronics	32 Demo Monitor	1796132400"
[ "$(sort "$WORK/bt.tsv")" = "$(echo "$want_bt" | sort)" ] || { echo "bluetooth devices: FAIL"; cat "$WORK/bt.tsv"; exit 1; }
busybox awk -v SALT=1 -v IDENT=0 -v BTCO="$WORK/co.txt" -v DEVICES="$WORK/btanon.tsv" -v LIVE="$WORK/btanon.json" \
    -f "$PULSE/pulse_parse.awk" < "$WORK/btfeed" > /dev/null
if grep -qiE '44:0[1-4]|33440|speaker|monitor' "$WORK/btanon.tsv" "$WORK/btanon.json"; then echo "bluetooth ident=0: FAIL"; exit 1; fi
echo "bluetooth: ok"

mkdir "$WORK/run"
python3 "$HERE/sim_run.py" "$WORK/run"
busybox awk -v RUN="$WORK/run" -v TZOFF=-14400 -v SUMMARY="$WORK/summary.txt" \
    -f "$PULSE/pulse_report.awk" > /dev/null
for expect in "Arrivals: 08:00-09:00" "Departures: 16:00-17:00" "Quietest: 20:00-07:00" "Always-on: 3 of" "Bluetooth: peak"; do
    grep -q "$expect" "$WORK/summary.txt" || { echo "report: FAIL ($expect)"; cat "$WORK/summary.txt"; exit 1; }
done
# A run that starts 5 min into a slot (like 15:20 in the 15:15 slot) and
# stops 3 min into the next: the first slot counts (10 min inside the run,
# 9 heartbeats), the 3-minute tail doesn't (too short to mean anything)
mkdir "$WORK/late"
s=1796132700; start=$((s + 300))
echo "$start,started" > "$WORK/late/events.csv"
echo "$((s + 1080)),stopped,signal" >> "$WORK/late/events.csv"
for m in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "$((start + m * 60)),100"; done > "$WORK/late/heartbeat.csv"
printf '%s\n' "$s,7,21,2,19,5,5,0,34,17,26,0" "$((s + 900)),2,3,1,2,1,1,0,5,7,10,0" > "$WORK/late/buckets.csv"
: > "$WORK/late/presence.csv"
busybox awk -v RUN="$WORK/late" -v TZOFF=3600 -f "$PULSE/pulse_report.awk" > "$WORK/late/report.txt"
grep -q "Coverage: 1 of" "$WORK/late/report.txt" && grep -q "Bluetooth: peak 26" "$WORK/late/report.txt" \
    || { echo "report (late start): FAIL"; cat "$WORK/late/report.txt"; exit 1; }
echo "report: ok"
