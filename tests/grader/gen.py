#!/usr/bin/env python3
"""Synthetic 802.11 beacon frames with known IEs for the Grader engine.

    gen.py            writes one hex frame per line to stdout

No scapy: frames are assembled by hand with struct so the RSN / WPA1 / WPS IE
byte layout is explicit and matches what grader.sh parses. Each scenario pins a
BSSID and SSID so tests can look a grade up by SSID.
"""
import struct, sys

AC = b"\x00\x0f\xac"          # RSN suite OUI
MS = b"\x00\x50\xf2"          # Microsoft/WPA/WPS OUI

def ie(tag, data): return bytes([tag, len(data)]) + data

def rsn(group, pairwise, akms, rsncap):
    b = b"\x01\x00" + AC + bytes([group])
    b += struct.pack("<H", len(pairwise))
    for c in pairwise: b += AC + bytes([c])
    b += struct.pack("<H", len(akms))
    for a in akms: b += AC + bytes([a])
    b += struct.pack("<H", rsncap)
    return ie(48, b)

def wpa1(group=2, pairwise=(2,), akms=(2,)):      # legacy WPA (vendor type 1)
    b = MS + b"\x01" + b"\x01\x00" + MS + bytes([group])
    b += struct.pack("<H", len(pairwise))
    for c in pairwise: b += MS + bytes([c])
    b += struct.pack("<H", len(akms))
    for a in akms: b += MS + bytes([a])
    return ie(221, b)

def wps(locked, mfr=b"Acme", model=b"X1", dev=b"AP"):
    def attr(t, v): return struct.pack(">H", t) + struct.pack(">H", len(v)) + v
    body = MS + b"\x04"
    body += attr(0x104A, b"\x10")                 # version 1.0
    body += attr(0x1044, b"\x02")                 # setup state: configured
    body += attr(0x1057, bytes([locked]))         # AP setup locked
    body += attr(0x1021, mfr) + attr(0x1023, model) + attr(0x1011, dev)
    return ie(221, body)

def rsnx(cap=0x20): return ie(244, bytes([cap]))  # e.g. SAE H2E

def beacon(bssid, ssid, cap, ies, radiotap=False):
    b = bytes.fromhex(bssid)
    mac = b"\x80\x00" + b"\x00\x00" + b"\xff" * 6 + b + b + b"\x00\x00"
    body = b"\x00" * 8 + struct.pack("<H", 100) + struct.pack("<H", cap)
    body += ie(0, ssid.encode()) + ie(3, bytes([6]))
    for x in ies: body += x
    frame = mac + body
    if radiotap:                                  # 8-byte radiotap header to exercise the skip path
        frame = b"\x00\x00" + struct.pack("<H", 8) + b"\x00" * 4 + frame
    return frame.hex()

CCMP, TKIP = 4, 2
PSK, SAE, DOT1X = 2, 8, 1
MFPC, MFPR = 0x0080, 0x00C0                        # capable; capable+required
SEC, OPEN = 0x0011, 0x0001                         # capability: ESS+privacy; ESS only

B = "0011223300%02d"
rows = [
    # bssid,          ssid,          cap,  ies,                                              radiotap
    (B % 1, "SecureCorp",  SEC, [rsn(CCMP, [CCMP], [SAE], MFPR)],                      False),  # TOUGH
    (B % 2, "MixedNet",    SEC, [rsn(CCMP, [CCMP], [PSK, SAE], MFPR)],                 False),  # SOLID (transition)
    (B % 3, "OfficeWiFi",  SEC, [rsn(CCMP, [CCMP], [PSK], MFPR)],                      False),  # FAIR
    (B % 4, "HomeNet",     SEC, [rsn(CCMP, [CCMP], [PSK], 0x0000)],                    False),  # WEAK (no PMF)
    (B % 5, "OldRouter",   SEC, [rsn(TKIP, [TKIP], [PSK], MFPR)],                      False),  # WEAK (TKIP)
    (B % 6, "NETGEAR77",   SEC, [rsn(CCMP, [CCMP], [PSK], 0x0000),
                                 wps(0, b"Netgear", b"R7000", b"NETGEAR77")],          False),  # FLIMSY (WPS open)
    (B % 7, "LockedWPS",   SEC, [rsn(CCMP, [CCMP], [PSK], 0x0000), wps(1)],            False),  # WEAK (WPS locked)
    (B % 8, "FreeWiFi",    OPEN, [],                                                   False),  # OPEN
    (B % 9, "LinksysWEP",  SEC, [],                                                    False),  # OPEN (WEP: privacy, no RSN)
    (B % 10, "TransNoPMF", SEC, [rsn(CCMP, [CCMP], [PSK, SAE], 0x0000)],               False),  # WEAK (transition, no PMF)
    (B % 11, "eduroam",    SEC, [rsn(CCMP, [CCMP], [DOT1X], MFPR)],                    False),  # SOLID (enterprise)
    (B % 12, "RadiotapAP", SEC, [rsn(CCMP, [CCMP], [PSK], MFPR)],                      True),   # FAIR (radiotap-wrapped)
    (B % 13, "H2ENet",     SEC, [rsn(CCMP, [CCMP], [SAE], MFPR), rsnx()],              False),  # TOUGH + RSNX flag
]

for bssid, ssid, cap, ies, rt in rows:
    print(beacon(bssid, ssid, cap, ies, rt))
