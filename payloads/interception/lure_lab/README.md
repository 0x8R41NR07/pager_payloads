# Lure Lab

A/B testing for bait SSIDs: which network names actually draw clients to the
Pager's Open AP.

- **BOARD**: every SSID that caught clients or sits in your pool, ranked, with a
  tag (HOT / KEEP / WILD / NEW / DROP; the line under the list explains the
  selected one, the KEY tab explains all of them).
- **LIVE**: catches as they happen (needs the alert payload below).
- **TEST**: Lure Lab opens here, on the list picker, with your last list
  and settings selected: press A and the test starts. It runs while Lure Lab
  is open (max 4 h). The ranking is clients per hour on air; ASKED counts
  devices that probed for the name. Your pool, the SSID allow list and pool
  collection are saved first and come back when you leave Lure Lab, stop the
  test, after 4 h, or (after a crash or power-off) on the next start of Lure
  Lab. The Pager can't report whether Advertising Networks was on, so a test
  always ends with it off.
- **MODE** switch in the list picker:
  - ALL AT ONCE (default): every name on air for the whole test, side by
    side, so a person picks between them in the Wi-Fi list. Most airtime per
    name. iPhones sort the list alphabetically, so names near the top have an
    edge; keep lists short (6-8 names).
  - 10 MIN ROUNDS: names take turns, each judged on its own; every name gets
    the same airtime spread over the same hours.
- **JOINABLE** switch in the list picker: ON AIR ONLY keeps only the names on
  air in your SSID allow list (filter in allow mode), so Mimic can't pull
  devices onto any other name. Allow list and filter mode come back afterwards.
- **Mimic must stay on.** Advertising only sends beacons; joining a pool name
  is Mimic's job. With Mimic off, phones see the name but can't connect, and
  the TEST tab shows MIMIC OFF: NO JOINS.
- **PRUNE**: tick DROP candidates and remove them from the pool.

Dropping or adding pool SSIDs asks first (CONFIRMATION_DIALOG); a test needs no
confirmation because leaving Lure Lab undoes it. Pool edits made
while a test runs go into the saved pool, so they survive the restore.

## Results

Every test leaves a folder behind, also when you end it early:

```
/root/loot/lurelab/results/<date>_<time>_<list>/
  report.html   self-contained dashboard: leaderboard, catch-rate bars, timeline
  results.tsv   rank, ssid, airtime_s, clients, clients_per_hour, asked
  catches.tsv   every join during the test (time, client, ssid, counted 1/0)
  rounds.tsv    which name was on air when
  names.txt, probers.tsv, test.log, state
```

A join counts for a name while that name was on air (plus 2 min grace), each
client once per name, the same rule as the TEST tab. Joins come from the alert
payload's `live.tsv` and PineAP's `hostap_client` table, so a test still has
results when the alert was off.

Open `report.html` on the laptop (or straight off the device): it has no
JavaScript and loads nothing external, so it renders anywhere offline and
drops into an engagement report as-is. It is rebuilt whenever results are
saved, from the same TSVs, so deleting it and re-running `lurelab_report.sh
<folder>` regenerates it.

Copy them to the laptop: `scp -r root@172.16.52.1:/root/loot/lurelab/results .`

## Test lists

One SSID per line, `#` lines are skipped, max 200 names:

```
/root/loot/lurelab/lists/<name>.txt
```

An `example.txt` is created on first start. Copy your own from the laptop:

```
scp hotel.txt root@172.16.52.1:/root/loot/lurelab/lists/
```

Brand-new names only catch people who tap them in their Wi-Fi list; phones
join an open network on their own only if they joined that name before.

## Install

```
tools/install.sh interception/lure_lab
tools/install.sh alerts/pineapple_client_connected/lure_lab
```

`tools/install.sh` builds the screen program (`src/lurelab_ui.c`, clang + lld,
mips32r2 soft-float, freestanding) and converts `assets/splash.png`.

## Files

- `payload.sh`: menu payload, screen loop, confirmations
- `lurelab_test.sh`: detached test runner (`start <list>` / `restore`)
- `lurelab_report.sh`: builds `report.html` from a results folder (pure bash + busybox awk, runs on the Pager)
- `/root/loot/lurelab/`: `live.tsv`, `pool.tsv`, `actions.tsv`, `lists/`, `test/`

## Status

Firmware 2.1.0. Tested on hardware: screen, splash, board, legend (yes);
TEST runner (rounds broadcast, pool comes back) yes; joins during a test (Kali box joined "WiFi"); ON AIR ONLY switch, confirmations (not yet). Off-device tests:
`tests/lurelab/runner_test.sh` (incl. report.html generation + HTML escaping).

Authorized use only: your own devices, or an engagement where luring clients
is in scope.
