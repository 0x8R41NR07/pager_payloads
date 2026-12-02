#!/usr/bin/env python3
"""PNG (480x222, landscape) → raw RGB565 little-endian, row-major, as pagerkit's
pk_fb holds it (pk_present rotates it onto the portrait panel).
    tools/png2raw.py in.png out.raw"""
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
if im.size != (480, 222):
    im = im.resize((480, 222), Image.LANCZOS)
out = bytearray()
px = im.load()
for y in range(222):
    for x in range(480):
        r, g, b = px[x, y]
        out += (((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)).to_bytes(2, "little")
open(sys.argv[2], "wb").write(out)
