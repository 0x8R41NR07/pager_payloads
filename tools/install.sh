#!/usr/bin/env bash
# Copy a payload to the Pager at /root/payloads/user/<category>/<name>, or for
# alert payloads (payloads/alerts/<event>/<name>) at /root/payloads/alerts/...
# Payloads with a src/ folder get their native screen programs built first
# (tools/build-native.sh); src/ and assets/ themselves aren't copied.
#
# Usage: tools/install.sh <category>/<name> [host]
#   payload  a directory under payloads/ (e.g. reconnaissance/pulse,
#            alerts/pineapple_client_connected/lure_lab)
#   host     default 172.16.52.1 (Pager over USB-C)
set -euo pipefail

PAYLOAD="${1:?usage: tools/install.sh <category>/<name> [host]}"
PAYLOAD="${PAYLOAD%/}"
HOST="${2:-172.16.52.1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/payloads/$PAYLOAD"
case "$PAYLOAD" in
    alerts/*) DEST="/root/payloads/$PAYLOAD" ;;
    recon/*)  DEST="/root/payloads/$PAYLOAD" ;;   # targeted (context-menu) payloads: recon/access_point/<name>, recon/client/<name>
    *) DEST="/root/payloads/user/$PAYLOAD" ;;
esac

[ -f "$SRC/payload.sh" ] || { echo "no payload at $SRC" >&2; exit 1; }
for f in "$SRC"/*.sh; do bash -n "$f"; done
"$ROOT/tools/build-native.sh" "$SRC"

echo "Installing to root@$HOST:$DEST"
# Upload to a temp dir first so a failed transfer never leaves a half-written payload.
tar -C "$SRC" --exclude=./src --exclude=./assets -cf - . | ssh "root@$HOST" "
  set -e
  mkdir -p '$(dirname "$DEST")'
  rm -rf '$DEST.new'
  mkdir '$DEST.new'
  tar -xf - -C '$DEST.new'
  rm -rf '$DEST'
  mv '$DEST.new' '$DEST'
  ls -l '$DEST'
"
echo "Done. Find it under Payloads on the Pager (reopen the list to refresh)."
