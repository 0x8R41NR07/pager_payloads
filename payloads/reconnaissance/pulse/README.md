<img width="1600" height="840" alt="1e2f432c-127f-436f-a788-b102d0f8490d" src="https://github.com/user-attachments/assets/c0e3c1dd-5a19-4baf-b7cb-b3cb7a442fad" />

# Pulse

Pattern-of-life profiler for the WiFi Pineapple Pager, with a live dashboard.
Leave it at a site for hours or days: it names the Wi-Fi and Bluetooth
devices around it, shows their signal live in your browser, lets you scrub back through the
whole run, and reports when the place is busy, when it's empty, and when
people arrive and leave. Useful for timing a physical engagement.

**Status:** v0.3 (adds Bluetooth via the Pager's blue5 scanner, firmware 2.0+). First hardware run 2026-10-22 (firmware 1.1.3); rechecked on
Pager firmware 2.1.0 on 2026-12-01 (still OpenWrt 24.10.1). Capture, live
dashboard and data flow work; long runs and the open items below are still to
check.

## The dashboard

When a run starts, the Pager shows a QR code. Join the Pager's management
network, scan it, and you get `http://172.16.52.1:8052/`:

- **Live waterfall:** one row per device (name or maker, MAC), one column
  per 10 seconds over the last 10 minutes, coloured by signal strength with
  the dBm value in each cell when there's room. The newest column glows; the
  right edge shows each device's current dBm.
- **Time machine:** the whole run as a strip of Wi-Fi (amber) and Bluetooth
  (blue) device counts, one point per 5, 10, 15 or 30 minutes (the **Points**
  menu; *auto* picks the finest that fits, your choice is remembered in the
  browser). The interval still filling is a dashed tail; capture gaps are hatched.
- **Window:** 15 m, 30 m, 45 m, 1 h, 3 h, 12 h or 24 h. Up to 1 h the columns are
  1 minute wide (from `fine/<hour>.csv`), from 3 h on 5 minutes (`hist.csv`).
- **Device list:** shows about 12 devices and scrolls inside its box; the time
  axis stays on top while you scroll.
  Drag across it (or use the arrow keys) to see the waterfall at any point in
  3, 12 or 24 hour windows at 5-minute resolution, or press Play to watch the
  site fill and empty. Live returns to now.
- **Pattern of life:** day × hour grid and the headline facts: busiest
  moment, when people arrive and leave, the quietest window, always-on devices.
- Filter by name, vendor or MAC; show only fixed, probing or connected
  devices; sort by signal, recency, first seen or name.

Open `www/index.html?demo` in any browser to see it with a synthetic office.

## What Pulse sees

Two captures run on PineAP's monitor interface (`wlan1mon`):

| Frames | Gives | Kind in the dashboard |
|--------|-------|----------------------|
| Probe requests, devices with a fixed MAC | MAC, maker (OUI), WPS device name if broadcast | fixed |
| Probe requests, randomized MAC | one row per radio fingerprint per band; maker when its vendor IEs give it away (Apple, Samsung) | probing |
| Data frames to an access point | connected clients; phones keep one MAC per network while connected | connected |

Names come from the WPS element that printers, TVs, Windows PCs and some
Android phones put in their probe requests (e.g. `HP-LaserJet-M404`,
`DESKTOP-7Q2LK`). Pulse doesn't connect to anything or send any frames.

With `BT=1` (the default), Pulse also asks blue5, the Pager's own Bluetooth
scanner, every 10 seconds which devices it heard (`blue5ctl fetch`). It only
reads blue5's list; it doesn't scan or connect itself.

| Source | Gives | Kind in the dashboard |
|--------|-------|----------------------|
| blue5 (BLE + Classic) | address, maker from the company ID, service UUID or OUI, broadcast name; for Apple devices what they're doing (Nearby, Find My, AirPods, Handoff, AirPlay) | Bluetooth |

This is where idle phones show up: a phone that hardly probes for Wi-Fi still
advertises over BLE several times a second, and so do watches and earbuds.
Devices weaker than `BT_MIN_RSSI` (-90 dBm) are left out, which mostly drops
neighbours through walls.

A phone that probes *and* is connected shows as two rows (its probing
fingerprint and its per-network MAC); nothing passive reliably links the two.

## How it counts

Counts come from probe requests only, as two bounds per 15-minute slot:

- **low** = fixed-MAC devices + distinct fingerprints of randomized-MAC
  probes (max over bands). Identical phones share a fingerprint, so this
  undercounts.
- **high** = every distinct MAC. A phone that rotates its MAC within a slot
  counts more than once, so this overcounts.

The truth is in between; the shape over time is what matters. Connected
clients are shown separately, and so is Bluetooth (`bt` = distinct addresses
per slot, drawn as the blue line). Bluetooth isn't added to low/high: it counts
devices, not people (a phone, a watch and earbuds are three), and BLE random
addresses rotate about every 15 minutes, so it overcounts like high does. Idle phones transmit rarely, so expect
undercounts.

Gaps are not zeros: the daemon writes a heartbeat every minute it's alive,
and a slot only counts if two thirds of it was covered.

## Usage

1. Make sure PineAP is running. Pulse sees whatever channels PineAP hops
   across; it doesn't change channels.
2. Run **Pulse → Start new run**. It asks for your UTC offset (remembered),
   confirms the Pager's clock (and lets you set it, since time of day is the
   whole point), and how long to run: until stopped, 8 h, 24 h, 3 or 7 days.
3. Scan the QR code for the dashboard. The capture runs in the background;
   you can leave the payload.
4. Run Pulse again for **Status**, **Show dashboard** or **Stop + report**.
   A run also stops at its end time or at 10% battery. The dashboard stays up
   after a run for review until you turn it off from the menu.

Settings at the top of `payload.sh`:

| Setting | Default | |
|---------|---------|---|
| `IDENT` | 1 | 0 = no MACs or device names anywhere (rows show a short hash and the maker) |
| `DATA_FRAMES` | 1 | 0 = probe requests only (less CPU) |
| `BT` | 1 | 0 = no Bluetooth (also off by itself when blue5 isn't running) |
| `BT_POLL` | 10 | seconds between Bluetooth polls (a poll costs ~12 ms) |
| `BT_MIN_RSSI` | -90 | ignore weaker Bluetooth devices; empty = keep all |
| `WEB` | 1 | 0 = no dashboard |
| `WEB_IP` / `WEB_PORT` | 172.16.52.1 / 8052 | the dashboard only listens on the Pager's management network |
| `HIST_RES` | 300 | seconds per time-machine column (views of 3 h and longer) |
| `FINE_RES` | 60 | seconds per column for the 15 min to 1 h views; empty = off |
| `BUCKET` | 900 | seconds per counting slot |
| `BATTERY_FLOOR` | 10 | stop the run at this battery % |

## Output

In `/root/loot/pulse/run-<YYYYMMDDHHMM>/`:

| File | Contents |
|------|----------|
| `report.txt` | Summary, day × hour heatmap, hour-of-day profile (text) |
| `hourly.csv` | `date,hour,low_avg,high_avg,probes,bt_avg` |
| `buckets.csv` | Per slot: `start,low,high,fixed,rand_macs,fp24,fp5,fp6,probes,connected,bt,bt_public` |
| `hist.csv` | Time machine: `window,device,peak_dbm,frames` |
| `fine/<hour>.csv` | Same at 1-minute windows, one file per hour (short views) |
| `devices.tsv` | `device, mac, kind, vendor, name, first_seen` (last line per device wins) |
| `heartbeat.csv` | One line per minute the capture was alive (`epoch,battery`) |
| `presence.csv` | `slot,hash` for fixed MACs, for the always-on count |
| `events.csv` | Start / stop / restarts |

The live view (`live.json`, `status.json`) is kept in RAM under `/tmp/pulse/www`,
so the flash isn't written every few seconds.

## Privacy

With `IDENT=1` (the default) Pulse records which device was where and when,
by MAC or Bluetooth address and sometimes by a name the device broadcasts
(Bluetooth names are often personal, like "Anna's AirPods"). That's tracking, not
just counting: use it only where you are authorized to, and treat the loot
directory as sensitive. `IDENT=0` keeps the dashboard and report but writes
no MACs, Bluetooth addresses or names: devices become salted hashes whose salt only exists in the
capture process's memory, so they can't be linked back to MACs or across
runs. Radio fingerprints are never written to disk in either mode.

The dashboard has no login. It binds only to the Pager's management address,
so it's reachable from the Pager's own network, not from a network the Pager
is a client on.

## Requirements

`tcpdump`, busybox `awk` and `hexdump`, `blue5ctl` for Bluetooth (firmware 2.0+), and for the dashboard busybox `httpd` or
`uhttpd` (offered via opkg if neither exists; nautilus and virtual pager
enhancer install it the same way). No Python.

Stock firmware (OpenWrt 24.10.1, mipsel_24kc, up to Pager 2.1.0) ships neither
web server, and a firmware update removes an installed uhttpd, so install it
again after flashing. The evil portal payloads install nginx + PHP the same way,
too. To install uhttpd without putting the Pager online (all its libraries are already there):

```bash
curl -sfL https://downloads.openwrt.org/releases/24.10.1/packages/mipsel_24kc/base/uhttpd_2025.07.06~7e64e8ba-r5_mipsel_24kc.ipk \
  | ssh root@172.16.52.1 'cat > /tmp/uhttpd.ipk && sha256sum /tmp/uhttpd.ipk'
# compare with the SHA256sum in that feed's Packages index, then:
ssh root@172.16.52.1 'opkg install /tmp/uhttpd.ipk && rm /tmp/uhttpd.ipk \
  && /etc/init.d/uhttpd stop; /etc/init.d/uhttpd disable'
```

The last step matters: OpenWrt's package otherwise starts its own server on
ports 80/443 on every interface at boot. Pulse starts uhttpd itself, bound to
the management address only. The vendor list is the
Pager's own `/lib/hak5/oui.txt`.

## Files

```
payload.sh          UI: start / status / dashboard / stop / report
pulse_capture.sh    daemon: two tcpdumps + blue5 poll → joiner → FIFO → parser; heartbeat; stop rules
pulse_join.awk      one line per frame, so both captures can share the FIFO
pulse_parse.awk     fingerprints, counts, devices, history, live JSON
pulse_report.awk    text report and hourly CSV; also time helpers
www/index.html      the dashboard (single file, works offline)
www/LICENSE-vga-font.txt
```

The dashboard's pixel font is PxPlus IBM VGA 8x16 from
[The Ultimate Oldschool PC Font Pack](https://int10h.org/oldschool-pc-fonts/)
by VileR, CC BY-SA 4.0, embedded as an ASCII subset.

## Testing

Off-device, `tests/pulse/run.sh` (repo root) checks with busybox awk:

- counts against synthetic probe requests with known answers (radiotap TSFT
  and FCS handling included)
- device rows: WPS device name, OUI vendor, connected clients from data
  frames, and that `IDENT=0` writes no MAC or name
- Bluetooth: real `blue5ctl fetch` rows (`tests/pulse/blue5_fetch.txt`):
  counts, maker from company ID / service UUID / OUI, Apple Continuity type,
  names, and nothing identifying with `IDENT=0`
- the report against a simulated 3-day office

Also run off-device: the full start → dashboard → status → stop lifecycle with
stubbed Pager commands, the real daemon fed by a fake tcpdump, and busybox
httpd serving the dashboard (screenshots checked at desktop and phone width).

Still to verify on hardware:

- [x] Capture daemon survives the payload exiting (`setsid`); the Pager runs a
      copy of `payload.sh` from `/tmp` and passes the real folder in `PAYLOAD_HOME`.
      Rechecked on 2.1.0, whose launcher kills a payload's processes when it is
      stopped: a plain `&` child dies, `setsid` (and procd, start-stop-daemon) survive
- [ ] Web server started by the Pager's own launcher with the port-check fix
      (verified via ssh with the payload environment; see `web.log` if it fails)
- [x] `BATTERY_PERCENT` is a real binary (`/usr/bin`), so the daemon can call it
- [ ] Pager's tcpdump output matches (`-tt` epoch, `NNNN MHz`, `-NNdBm signal`,
      `BSSID: SA: DA:` order for to-DS data frames)
- [x] Both capture filters compile on `wlan1mon` (tcpdump 4.99.5)
- [x] Web server: busybox has no `httpd` (and no `--list`; probe with exit code 127); uhttpd installed offline (see Requirements), serves the page and follows the `data` symlink
- [x] `/lib/hak5/oui.txt` format is `XX:XX:XX<tab>Vendor` (40,555 entries on 2.1.0)
- [ ] CPU load with `DATA_FRAMES=1` in a busy place (MT7628AN: single-core 580 MHz MIPS)
- [x] Clock confirmation and UTC offset default (`date +%z`; on 1.1.3 `date`
      labelled any zone "UTC", on 2.1.0 it shows the real offset, e.g. `+01`)
- [ ] `date -s @epoch` when the clock is wrong, `PROMPT_QR`, `LIST_PICKER`'s default argument
- [x] Live dashboard shows live data from the Pager
- [x] 2.1.0: payloads start without an exported PATH, so `setsid uhttpd` failed
      ("can't execute"); payload.sh now exports PATH and runs uhttpd by full path
- [ ] Storage growth over a multi-day run (short runs on 1.1.3 were ~45 KB)
- [x] blue5 runs by default on 2.1.0 (`/etc/init.d/blue5`, enabled); `blue5ctl fetch` takes ~12 ms
- [ ] Bluetooth on a real run: rows, counts, CPU next to the two tcpdumps
