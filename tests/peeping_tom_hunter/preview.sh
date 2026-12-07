#!/usr/bin/env bash
# Build a served folder with REAL engine output + a sample locate feed, and serve
# it on the LAN so you can open the PEEPING TOM HUNTER web UI on your phone.
#
#   bash tests/peeping_tom_hunter/preview.sh          # serve to your LAN
#   bash tests/peeping_tom_hunter/preview.sh --local  # localhost only
#
# Off-device preview only (no Pager). Ctrl-C to stop. Tap "Demo" in the page to
# feel the live meter + heatmap without any device.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
LS="$ROOT/payloads/reconnaissance/PEEPING_TOM_HUNTER"
DIR=$(mktemp -d)
PORT=8777
trap 'rm -rf "$DIR"' EXIT

command -v sqlite3 >/dev/null 2>&1 || { echo "need sqlite3"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "need python3"; exit 1; }

DB="$DIR/recon.db"
sqlite3 "$DB" < "$HERE/fixtures/recon_cameras.sql"
LENS_BT=1 BT_SRC="cat $HERE/fixtures/blue5_sample.txt" \
  bash "$LS/peepingtomhunter.sh" "$DB" "$DIR" "$LS/cameras.tsv" >/dev/null 2>&1
rm -f "$DB" "$DIR"/.recon.copy.db
cp "$DIR/cameras_found.tsv" "$DIR/found.tsv"
cp "$LS/www/index.html" "$DIR/index.html"
printf '{"mac":"ec:71:db:aa:bb:01","vendor":"Wyze","name":"Wyze_1234","rssi":-54,"peak":-48,"ts":%s}\n' "$(date +%s)" > "$DIR/locate.json"

BIND=0.0.0.0
[ "${1:-}" = "--local" ] && BIND=127.0.0.1
IP=$(ip -4 addr show scope global 2>/dev/null | awk '/inet /{sub(/\/.*/,"",$2);print $2;exit}')
echo
echo "PEEPING TOM HUNTER preview — serving $DIR"
echo "  on this machine : http://127.0.0.1:$PORT/"
[ "$BIND" = "0.0.0.0" ] && [ -n "$IP" ] && echo "  on your phone   : http://$IP:$PORT/   (same Wi-Fi)"
echo "  (tap 'Demo' in the page for the live meter + heatmap, no device needed)"
echo "  Ctrl-C to stop."
echo
cd "$DIR" && exec python3 -m http.server "$PORT" --bind "$BIND"
