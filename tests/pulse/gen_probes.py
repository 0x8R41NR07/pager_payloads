# Synthetic probe requests with known ground truth for pulse_parse.awk
# Usage: gen_probes.py out.pcap   (T0 env = first bucket epoch)
import sys
from scapy.all import RadioTap, Dot11, Dot11ProbeReq, Dot11Elt, Dot11QoS, wrpcap, raw
import os, time
T0 = int(os.environ.get("T0", 1792656000))  # must be divisible by 900
def ies(kind, ssid=b""):
    rates24 = b"\x02\x04\x0b\x16\x0c\x12\x18\x24"
    rates5 = b"\x0c\x12\x18\x24\x30\x48\x60\x6c"
    if kind == "P1":   # phone model 1
        return (Dot11Elt(ID=0, info=ssid)/Dot11Elt(ID=1, info=rates24)/Dot11Elt(ID=3, info=b"\x06")
                /Dot11Elt(ID=45, info=b"\x2d\x01"+b"\x00"*24)/Dot11Elt(ID=127, info=b"\x04\x00\x0a\x02\x01\x40\x40\x80")
                /Dot11Elt(ID=221, info=b"\x00\x17\xf2\x0a\x00\x01"))
    if kind == "P2_24":
        return (Dot11Elt(ID=0, info=ssid)/Dot11Elt(ID=1, info=rates24)/Dot11Elt(ID=50, info=b"\x30\x48\x60\x6c")
                /Dot11Elt(ID=3, info=b"\x01")/Dot11Elt(ID=45, info=b"\xef\x01"+b"\x00"*24)
                /Dot11Elt(ID=255, info=b"\x23"+b"\x01"*20))
    if kind == "P2_5":
        return (Dot11Elt(ID=0, info=ssid)/Dot11Elt(ID=1, info=rates5)/Dot11Elt(ID=45, info=b"\xef\x01"+b"\x00"*24)
                /Dot11Elt(ID=191, info=b"\x00"*12)/Dot11Elt(ID=255, info=b"\x23"+b"\x01"*20))
    if kind == "X":    # IoT device with global MAC
        return Dot11Elt(ID=0, info=ssid)/Dot11Elt(ID=1, info=rates24)
def probe(t, mac, kind, freq=2437, ssid=b"", fcs=False, tsft=False):
    present = "Flags+Channel+dBm_AntSignal"
    kw = dict(Flags="FCS" if fcs else 0, ChannelFrequency=freq, ChannelFlags=0x00a0 if freq < 3000 else 0x0140, dBm_AntSignal=-50)
    if tsft:
        present = "TSFT+" + present; kw["mac_timestamp"] = 12345
    rt = RadioTap(present=present, **kw)
    p = rt/Dot11(type=0, subtype=4, addr1="ff:ff:ff:ff:ff:ff", addr2=mac, addr3="ff:ff:ff:ff:ff:ff")/Dot11ProbeReq()/ies(kind, ssid)
    if fcs:
        p = RadioTap(raw(p) + b"\x2a\x02\xab\xcd")  # trailing FCS bytes
    p.time = t
    return p
if len(sys.argv) > 2 and sys.argv[2] == "wps":
    # Printer-style probe with a WPS IE (device name), plus a client data frame
    wps = (b"\x00\x50\xf2\x04" + b"\x10\x4a\x00\x01\x10" + b"\x10\x21\x00\x02HP"
           + b"\x10\x23\x00\x0fLaserJet M404dn" + b"\x10\x11\x00\x0bHP-Printer\"3")
    p = (RadioTap(present="Flags+Channel+dBm_AntSignal", Flags=0, ChannelFrequency=2412, ChannelFlags=0xa0, dBm_AntSignal=-71)
         /Dot11(type=0, subtype=4, addr1="ff:ff:ff:ff:ff:ff", addr2="00:11:22:aa:bb:cc", addr3="ff:ff:ff:ff:ff:ff")
         /Dot11ProbeReq()/Dot11Elt(ID=0, info=b"")/Dot11Elt(ID=1, info=b"\x82\x84")/Dot11Elt(ID=221, info=wps))
    p.time = T0 + 5
    d = (RadioTap(present="Flags+Channel+dBm_AntSignal", Flags=0, ChannelFrequency=2437, ChannelFlags=0xa0, dBm_AntSignal=-48)
         /Dot11(type=2, subtype=8, FCfield=0x01, addr1="aa:aa:aa:aa:aa:01", addr2="3a:11:22:33:44:55", addr3="ff:ff:ff:ff:ff:ff")/Dot11QoS()/(b"x" * 20))
    d.time = T0 + 6
    wrpcap(sys.argv[1], [p, d], linktype=127)
    sys.exit()
pk = []
# Bucket 0: X (global) x2, P1 on two randomized MACs (one with SSID), P2 on 2.4 and 5 GHz (one rand MAC each)
pk += [probe(T0+10, "00:11:22:33:44:55", "X"), probe(T0+20, "00:11:22:33:44:55", "X", ssid=b"home")]
pk += [probe(T0+30, "da:a1:19:00:00:01", "P1"), probe(T0+40, "da:a1:19:00:00:02", "P1", ssid=b"corp", tsft=True)]
pk += [probe(T0+50, "7a:00:00:00:00:03", "P2_24"), probe(T0+60, "7a:00:00:00:00:04", "P2_5", freq=5180)]
# Bucket 1: X again, P1 with FCS present (must give the same fingerprint)
pk += [probe(T0+900+5, "00:11:22:33:44:55", "X"), probe(T0+900+6, "da:a1:19:00:00:09", "P1", fcs=True),
       probe(T0+900+7, "da:a1:19:00:00:0a", "P1")]
# Bucket 3 (bucket 2 empty): new global device
pk += [probe(T0+2700+1, "a4:83:e7:00:00:01", "X")]
wrpcap(sys.argv[1], pk, linktype=127)
