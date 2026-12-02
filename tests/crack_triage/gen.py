#!/usr/bin/env python3
# Make synthetic *.22000 files for the Crack Triage engine test. No real captures.
import os, sys, binascii
d = sys.argv[1]; os.makedirs(d, exist_ok=True)
def h(s): return binascii.hexlify(s.encode()).decode()
MIC="a"*32; AP="aa"*0; NONCE="bb"*32; EAPOL="cc"*121
def eapol(mac_ap, mac_sta, essid, mp):
    return f"WPA*02*{MIC}*{mac_ap}*{mac_sta}*{h(essid)}*{NONCE}*{EAPOL}*{mp}"
def pmkid(mac_ap, mac_sta, essid):
    return f"WPA*01*{MIC}*{mac_ap}*{mac_sta}*{h(essid)}"
def write(name, lines):
    with open(os.path.join(d, name), "w") as f:
        f.write("\n".join(lines) + "\n")
# UPC: QUICK family, full AUTH handshake (pair 02)
write("a.22000", [eapol("001122334455","665544332211","UPC1234567","02")])
# FRITZ!Box: ISP family, PMKID
write("b.22000", [pmkid("aabbccddeeff","112233445566","FRITZ!Box 7490")])
# Home network "CoffeeHouse": WORDS, AUTH + an extra CHAL dup from same AP
write("c.22000", [eapol("0a0b0c0d0e0f","1a1b1c1d1e1f","CoffeeHouse","05"),
                  eapol("0a0b0c0d0e0f","2a2b2c2d2e2f","CoffeeHouse","00")])
# Unknown family, only a CHAL (pair 00): MAYBE
write("d.22000", [eapol("fafbfcfdfeff","010203040506","RandomNet","00")])
# Unknown family, apless CHAL (pair 10): TRY, flag apless
write("e.22000", [eapol("de00ad00be00","0708090a0b0c","MyPhoneNet","10")])
# Netgear: LONG family, AUTH with nc flag (82 = pair2 + nc)
write("f.22000", [eapol("777777777777","888888888888","NETGEAR42","82")])
# empty 22000 (WPA3/SAE capture, no hash) -> NONE
write("g.22000", [])
