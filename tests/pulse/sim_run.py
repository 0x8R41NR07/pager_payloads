# Simulated 3-day run: office pattern, local time UTC-4, gap on day 2 13:00-16:00 local
import random, sys
random.seed(1)
run = sys.argv[1]; TZ = -4*3600
start = 1792656000 - TZ - 6*3600   # local 2026-10-22 18:00 (Thu)
end = start + 3*86400
hb = open(f"{run}/heartbeat.csv", "w"); bk = open(f"{run}/buckets.csv", "w"); pr = open(f"{run}/presence.csv", "w")
def local_hour(t): return ((t + TZ) % 86400) // 3600
def gap(t): d = (t - start) // 86400; return d == 1 and 13 <= local_hour(t) < 16 + 2  # (day index from 18:00 start)
batt = 100
for t in range(start, end, 60):
    if gap(t): continue
    batt -= 0.02; hb.write(f"{t},{int(batt)}\n")
for b in range(start - start % 900, end, 900):
    if gap(b): continue
    h = local_hour(b); wd = ((b + TZ)//86400 + 4) % 7   # 0=Sun
    busy = 9 <= h < 17 and wd not in (0, 6)
    lo = random.randint(18, 25) if busy else (random.randint(4, 8) if 7 <= h < 20 else random.randint(0, 1))
    hi = lo + random.randint(lo//2, lo + 2)
    g = 3 + (2 if busy else 0)
    bk.write(f"{b},{lo+3},{hi+3},{g},{hi},{lo},0,0,{lo*12},0,{lo*2+4},{2 + (1 if busy else 0)}\n")
    for i in range(3): pr.write(f"{b},fixed{i}\n")
    if busy: pr.write(f"{b},visitor{random.randint(0,40)}\n")
