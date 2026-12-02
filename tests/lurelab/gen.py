#!/usr/bin/env python3
"""Made-up Lure Lab data: a pool of bait SSIDs and three days of catches.
    gen.py <dir> <now_epoch>   writes history.tsv, live.tsv (empty), pool.tsv"""
import random, sys
d, now = sys.argv[1], int(sys.argv[2])
random.seed(7)
pool = {  # ssid: (hours in pool, catches per day, clients)
    "Free_Airport_WiFi": (70, 9, 30), "Hotel Guest": (70, 5, 12), "Starbucks WiFi": (70, 4, 10),
    "eduroam": (70, 3, 5), "Telekom_FON": (70, 2, 6), "Bahn WIFI": (50, 1.5, 4), "Gäste-WLAN": (30, 1, 2),
    "FRITZ!Box 7590 XY": (70, 0, 0), "Linksys00042": (70, 0, 0), "NETGEAR77": (40, 0, 0), "Vodafone Homespot": (8, 0, 0),
    "DIRECT-roku-5G": (70, 0, 0), "ConferenceRoom-B": (6, 0.5, 1),
}
wild = {"iPhone von Demo": (0, 2, 1), "AndroidAP_1234": (0, 1, 1)}
macs = ["02%010x" % random.getrandbits(40) for _ in range(60)]
hist = []
for name, (hrs, perday, clients) in {**pool, **wild}.items():
    span = (hrs or 60) * 3600
    for _ in range(int(perday * span / 86400 + 0.5)):
        t = now - random.randint(60, span)
        h = ((t + 3600) // 3600) % 24                 # busier during the day
        if h < 7 and random.random() < .7: t += 9 * 3600
        if t >= now: t = now - random.randint(60, 3000)
        hist.append((t, random.choice(macs[:clients * 2] or macs[:1]), name))
hist.sort()
open(f"{d}/history.tsv", "w").write("".join(f"{t}\t{m}\t{s}\n" for t, m, s in hist))
open(f"{d}/live.tsv", "w").write("")
open(f"{d}/pool.tsv", "w").write("".join(f"{s}\t{now - h * 3600}\n" for s, (h, _, _) in pool.items()))
print(len(hist), "catches")
