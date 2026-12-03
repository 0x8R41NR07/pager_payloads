#!/usr/bin/env bash
# Build a payload's native screen programs for the Pager (MIPS 24KEc, musl,
# soft-float): every src/<name>.c becomes bin/<name with _ as ->.
# Freestanding (no libc on the Pager side): see lib/pagerkit/pk.h.
#
# Usage: tools/build-native.sh <payload dir>      e.g. payloads/interception/lure_lab
# Needs clang + lld (sudo apt install lld), and python3-pil for assets/*.png.
set -euo pipefail
DIR="${1:?usage: tools/build-native.sh <payload dir>}"
[ -d "$DIR/src" ] || exit 0
# Repo root on the include path, so payloads include "lib/pagerkit/pk.h" the same
# way regardless of how deep they sit (e.g. recon/access_point/<name> vs <cat>/<name>).
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$DIR/bin"
for c in "$DIR"/src/*.c; do
    out="$DIR/bin/$(basename "$c" .c | tr _ -)"
    clang --target=mipsel-linux-musl -march=mips32r2 -msoft-float -G0 -Os \
          -I "$ROOT" \
          -ffreestanding -fno-pic -mno-abicalls -nostdlib -static -fuse-ld=lld \
          -fno-stack-protector -Wall -Wno-unused-function \
          -Wl,-e,__start -Wl,--gc-sections -ffunction-sections -fdata-sections -s \
          -o "$out" "$c"
    echo "built $out ($(stat -c %s "$out") bytes)"
done
# images for the screen: assets/<name>.png → bin/<name>.raw (RGB565)
for png in "$DIR"/assets/*.png; do
    [ -f "$png" ] || continue
    python3 "$(dirname "$0")/png2raw.py" "$png" "$DIR/bin/$(basename "$png" .png).raw"
    echo "converted $png"
done
