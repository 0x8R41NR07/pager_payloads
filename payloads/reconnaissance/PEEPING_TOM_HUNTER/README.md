# PEEPING TOM HUNTER

<p align="center">
  <img src="./assets/splash.png" alt="PEEPING TOM HUNTER" width="480">
</p>

Passive wireless-camera sweep for the WiFi Pineapple Pager. Finds nearby security
cameras over **Wi-Fi and Bluetooth** — the hidden-camera-in-a-hotel-room use case —
**without transmitting a single packet**. Listen-only: it reads the recon daemon's
own database and does a passive Bluetooth scan.

- **Category:** reconnaissance (standalone, not a context-menu payload).
- **Tested on hardware:** NO — fully built + installed on the Pager; not yet exercised live.
- **Firmware target:** 2.1.0+.

## Status (2026-12-07)

Scaffolding started. Present so far:
- `cameras.tsv` — the camera-signature database (OUI / SSID / BT-UUID / BT-name),
  seeded from a survey of FlockAudit (PR 305) and Chasing Your Tail NG (PR 294).
- `peepingtomhunter.sh` — the detection+scoring **engine** (recon.db + optional blue5 →
  match vs `cameras.tsv` → `cameras_found.tsv` + `summary.kv`). Off-device tests in
  `tests/peeping_tom_hunter/run.sh` (23 assertions, all green): OUI/SSID evidence, confidence
  tiers, generic vs chipset handling, ordinary-AP rejection, BT name/UUID, no-db guard,
  strongest-first sort. Not yet run on hardware.
- `www/index.html` — the **mobile-first web UI** (self-contained, no frameworks/assets).
  Opens on a **live Radar view** — you at the centre, every Wi-Fi camera a dot placed by
  signal strength (closer ring = stronger = nearer), refreshed every few seconds as Recon
  re-scans each channel; tap a dot to drop into Locate for that camera. Plus the Found list
  (confidence-coloured cards, signal bars, evidence chips) + Locate view (big dBm readout,
  warmer/colder, peak-hold, sparkline, body-shadow hint) + the **walk-and-tag room-grid
  heatmap** (tap the cell where you're standing → it captures the live signal and colours it;
  hottest cell gets 📷; grid 3×3–6×6; marks saved per-target in localStorage).
  One-tap **Demo mode** simulates a camera so the whole UX can be felt on a phone with no
  device. Bottom tab bar, safe-area insets, `prefers-reduced-motion`, polling paused when
  the tab is hidden.
- `locate.sh` — the **RSSI locate sampler**: locks onto one camera, channel-locks Recon to
  its channel (`PINEAPPLE_EXAMINE_CHANNEL`, Client Profile technique), reads radiotap signal
  from `tcpdump -e` (or `blue5ctl` for BT) ~1×/s, and writes `locate.json` (web) + `locate.val`
  (panel). Tests `tests/peeping_tom_hunter/locate_test.sh` (9 assertions, all green): strongest-dBm
  parse, no-signal → null, BT read, separate www/loot outputs. Live capture needs hardware.
- `radar.sh` — the **live radar refresher** behind the dashboard's Radar view: reads the
  detected cameras from `cameras_found.tsv`, re-queries recon.db **read-only**
  (`file:…?mode=ro`, no copy) for each one's current signal every ~7 s, and writes `radar.json`
  for the web UI to poll. Wi-Fi only (recon.db-sourced); normalizes the lower-case/colon MACs
  to recon.db's upper-case/no-separator form. Tests `tests/peeping_tom_hunter/radar_test.sh`
  (12 assertions, all green) via `RADAR_SRC`/`RADAR_ONESHOT` — never touches real hardware off-device.
- `src/peepingtomhunter_ui.c` → `bin/peepingtomhunter-ui` — the **native panel screen** (its own
  crimson bench colour): FOUND list (confidence pills + signal bars), a live **LOCATE meter**
  (big dBm, bar, peak marker, warmer/colder, reads `locate.val` ~1.4×/s), and a KEY legend.
  Builds for MIPS (clang+lld, ~18.8 KB); host-render checked on all three views. Splash
  present (`assets/splash.png` → `bin/splash.raw`, crimson eyeball art, 480×222; fades in
  at launch before the sweep).
- `resilience.sh` — the **Resilience tester** (AUTHORIZED / own cameras only): deauths ONE
  Wi-Fi camera for a bounded window (default 10 s, capped 30) to check it fails safe —
  resolves the camera's AP from recon.db's `handshake` table, channel-locks, baselines,
  deauths (`PINEAPPLE_DEAUTH_CLIENT`), then times recovery. Writes `resilience.kv`
  (dropped / recovered / recovery_s). Bluetooth targets refused; restores hopping on exit.
  Tests `tests/peeping_tom_hunter/resilience_test.sh` (20 assertions, all green) via
  `RESIL_DRY`/`RESIL_SRC`/`RESIL_ONESHOT` — orchestration only, never transmits off-device.
- `payload.sh` — the **launcher**: checks recon.db, shows the splash, prints the web address
  up front, runs one passive sweep (auto-enables Bluetooth when blue5 is up, all `blue5ctl`
  calls `timeout`-wrapped), publishes `cameras_found.tsv` → `found.tsv` into the RAM web root,
  serves it via busybox httpd / uhttpd on `172.16.52.1:8053` (Pulse's pattern). Menu: Camera
  screen (panel takeover) / Locate a camera (pick → sampler → live meter) / Resilience test
  (own cams, double-confirmed) / Show dashboard (QR) / Sweep again / Turn dashboard off / Exit.
  The QR is only ever shown when the user picks it (no auto-modal — that transition froze the
  panel in the first on-device run, fixed 2026-12-07). `bash -n` clean.
- This README (design).

### Reaching the dashboard from a phone
The web server binds **all interfaces** (`0.0.0.0:8053`), and the payload logs a URL for every
address the Pager currently has. A phone can only load it if the phone is **on one of the
Pager's networks**:
- **USB to a computer** → `http://172.16.52.1:8053/` works from that computer only (a phone
  can't route to `172.16.52.1`).
- **Phone in the field** → bring up a network the phone can join: enable the Pager's management
  AP (it bridges to `br-lan`, so `172.16.52.1:8053` then works) and join it, **or** connect the
  Pager to the phone's hotspot and open the non-USB URL the payload prints.
If only the USB address is up, the payload says so and points to these options instead of
showing a QR a phone can't reach.

### Preview on your phone (off-device)
`bash tests/peeping_tom_hunter/preview.sh` builds a served folder from real engine output + a
sample locate feed and serves it on your LAN; it prints a `http://<ip>:8777/` URL to open
on a phone on the same Wi-Fi. Tap **Demo** for the live meter + heatmap with no Pager.

### Web data contract (what the device writes next to index.html)
- `found.tsv` — the engine's `cameras_found.tsv` verbatim (10 TAB cols). Polled every 3 s.
- `locate.json` — the live locate sampler's reading for the locked target:
  `{"mac","vendor","name","rssi","peak","ts"}`. Polled every 1 s. Absent = no target locked.
  (The locate sampler is a later, on-device piece; the UI already consumes this shape.)

**Decided 2026-12-07:** ONE payload (passive Detector + a guarded, own-cameras-only deauth
Resilience mode behind an on-screen confirm). Web UI = live RSSI meter + walk-and-tag
relative heatmap, served via uhttpd (Pulse pattern).

Built: `cameras.tsv`, engine, web UI, `payload.sh` launcher, the RSSI locate sampler, the
native panel screen, and the guarded Resilience mode.

**Performance (2026-12-07):** on a real, long-lived recon.db (26 MB — 137k `wifi_device`
rows, 149k `ssid` rows) the first on-device sweep took **2m18s** in busybox awk and *looked*
like a freeze. The engine now does the heavy filtering in SQLite before awk sees anything:
the device query is pre-filtered to the camera OUIs (126,749 → ~36 rows), the ssid query is
`GROUP BY`-deduped (149k → ~7k) and narrowed by a **sound `LIKE` prefilter** built from each
SSID pattern's mandatory literal core (so only camera-ish names, or SSIDs of camera-OUI
devices, reach the regex). Result: **~17s**, identical finds. awk still applies the exact ERE,
so accuracy is unchanged.

**Accuracy tuning (2026-12-07):** `cameras.tsv` was tightened against a real field recon.db —
on that data the finds dropped **45 → 15** and STRONG **21 → 6** (no detections of real
cameras lost). Changes: removed OUI `a0e4cb` (it matched a row of o2-WLAN home routers);
removed the bare Espressif/Realtek chipset OUIs (every ESP32/RTL gadget tripped them — DIY
cams are still caught by the `esp32cam`/`espcam` SSID names); demoted the TP-Link and
Raspberry Pi/Jetson OUIs (they make far more non-cameras than cameras) so a bare hit is
MAYBE/suppressed, not STRONG; and anchored the short SSID/BT words (`arlo`, `blink`, `nest`,
`cam`) to word boundaries so they stop matching "Karlo", "StinkerBlinker", "honest", etc.
The engine also now **suppresses a lone low-confidence hit** (needs a second signal). The
`LIKE` prefilter stays a sound superset of the anchored patterns, so the sweep is still ~16s.

Next: a hardware run (confirm live RSSI capture, channel-lock, the `blue5ctl` parse format,
and the deauth/recovery path on an own camera), and IEEE-verifying the remaining OUIs against
your own cameras (the Vivotek `0004f3` hit on an "ADAC_DIAG" AP is the kind of thing to check).

## Two parts (deliberately separated)

### A. Detector — passive (the travel tool)
Receive-only. Legal to run anywhere because it transmits nothing.
- **Wi-Fi:** read a read-only copy of `recon.db` (`wifi_device`, `ssid`) and match each
  device against `cameras.tsv` — OUI, the SSIDs it beacons, the SSIDs it probes for.
  A streaming camera also shows a sustained large-frame uplink; use `wifi_device.packets`
  growth (and optionally a short channel-locked `tcpdump` dwell) as a traffic signal.
- **Bluetooth:** `blue5ctl fetch -s rssi` (passive, read-only) — match device name and
  advertised service UUIDs against `cameras.tsv`. Bonus signal, never required.
- **Confidence** = combined score across signals (see `cameras.tsv` for the levels).
  A brand OUI or brand SSID/BT-name is strong; a chipset OUI or a generic word is a hint
  that needs a second signal.
- **Locate:** lock onto one detected device and show a live RSSI meter (bar + peak-hold +
  warmer/colder) to walk the room to it. Wi-Fi RSSI is steadiest via a channel-locked
  dwell (`PINEAPPLE_EXAMINE_CHANNEL` → read radiotap RSSI on `wlan1mon` → restore — the
  Client Profile technique); BT RSSI from `blue5ctl fetch -s rssi` polled.

### Web interface (Pulse uhttpd pattern) — DECIDED 2026-12-07
Served on-device like Pulse (uhttpd, phone browser is a far better locate display than the
panel). Three views:
1. **Radar** (the default) — a live overview of every Wi-Fi camera at once: you at the
   centre, each camera a dot placed by signal strength (closer = stronger = nearer), dots
   refreshing every few seconds as you move. Tap a dot to home in on it. Distance is *signal*,
   not compass direction (a single antenna can't tell you *which way*), and the readings come
   from recon.db so they refresh a touch slower than the channel-locked Locate meter — both
   limits are stated right in the view.
2. **Found list** — every detected camera: MAC, SSID/BT-name, vendor guess, band/channel,
   signal, confidence, evidence (which signals matched).
3. **Locate** — for a locked camera: a big live **RSSI meter** + history sparkline +
   peak-hold + warmer/colder, PLUS a **walk-and-tag relative heatmap**. You tap
   **"Mark here"** as you move around the room (optionally labelling corners); each mark
   logs the current RSSI, and the view renders a *relative* signal heatmap that points at
   the hot zone. Pure on-device render (SVG + a little JS), no external assets.

**Localization is relative, not absolute (honest limit).** A single static receiver can't
triangulate an (x,y); there's no reliable indoor positioning on the Pager. The heatmap is
built from *your* walked marks and shows *where the signal is strongest*, not GPS/floorplan
coordinates. It narrows the search to a zone; you confirm by eye at the hot spot. A
body-shadow spin (signal dips when the camera is behind you) gives a crude bearing.

### B. Resilience — active, **own cameras only**
Lock onto a camera **you own or are authorized to test** and `PINEAPPLE_DEAUTH_CLIENT`
it to check how well it detects, alerts on, and recovers from deauth — i.e. verify your
own setup fails safely. **This transmits.** It is walled off from the passive detector,
gated behind an explicit on-screen confirm, and authorized-use-only (see repo CLAUDE.md).
Never point it at anyone else's cameras — the hotel sweep is the passive detector above.

## Honesty / limits

- Finds **radio-active** cameras (streaming, cloud check-ins, BLE advertising). A camera
  recording to a local SD card with its radios off is invisible to any passive RF sweep,
  as is a purely wired PoE camera. PEEPING TOM HUNTER narrows the search; it is not a clean-room
  guarantee. The classic complement (lens-glint / IR) is out of scope for this hardware.
- `cameras.tsv` is **seeded, not verified** — OUI→vendor rows need checking against the
  IEEE registry and confirming on real cameras. OUI over-triggers (shared chipsets) and
  MAC randomization can hide the real vendor. That's why detection combines signals.

## Prior art (survey 2026-12-07)

No existing Pager payload targets consumer/hidden cameras for a room sweep.
- **FlockAudit (PR 305)** and **Flock_Detect (PR 351)** detect Flock Safety ALPR cameras
  only, by OUI + SSID + BLE — reused here for the IP/pro-cam OUIs and the technique.
- **Chasing Your Tail NG (PR 294)** is a "being followed?" tool; its `hotel_scan.py` +
  `bt_fingerprint.py` seeded the consumer OUIs, SSID patterns and BLE camera UUIDs.
- **rf baseline sentinel (PR 371)** detects "surveillance" generically by RF anomaly, with
  no camera fingerprinting — a different approach.

## Reuse

Client Profile channel-lock + blue5 facts, recon.db schema/join lessons, the shared
pagerkit screen scaffold, and Crack Triage's editable first-match-wins `*.tsv` pattern.

## Requirements

`sqlite3`, `tcpdump`, `iw`, `blue5ctl` (ship on 2.1.0). No python3 / hcxdumptool on device.
