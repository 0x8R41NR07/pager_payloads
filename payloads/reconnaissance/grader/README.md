# Grader

A passive security grade for every nearby access point, read straight from its
beacon. Nothing is transmitted. Grader listens on a monitor interface, parses
the RSN / WPA / WPS / RSNX information elements of each beacon and probe
response, and ranks the APs worst-first in plain words.

## Grades

| word | from the beacon |
|---|---|
| **TOUGH**  | WPA3-SAE, PMF required, no WPS — nothing practical |
| **SOLID**  | WPA3/WPA2 transition or enterprise, PMF required — needs an active attack |
| **FAIR**   | WPA2-PSK, PMF required, no WPS |
| **WEAK**   | WPA2-PSK with no PMF, or TKIP — deauth + capture is easy |
| **FLIMSY** | WPS enabled and unlocked — Pixie-Dust / PIN can pop it |
| **OPEN**   | open or WEP — no real protection |

Each AP also shows its **AKM** (PSK / SAE / PSK+SAE / 802.1X / OWE), **cipher**
(CCMP / TKIP), **PMF** (req / opt / no), **WPS** (lock / OPEN) with the make,
model and device name WPS broadcasts, and the **attacks that apply**.

Flags: **HASH** (red dot) = Crack Triage already has a crackable handshake for
this BSSID, so it floats to the top; **TRANS** = WPA2/WPA3 transition (downgradable);
**RSNX** = RSNX IE present.

- **LIST**: every AP, worst-first. UP/DOWN select, GREEN opens detail.
- **detail**: the full breakdown for one AP, with *why* that grade and *what to do*.
- **KEY**: the legend. LEFT/RIGHT toggles it.

## The Crack Triage link

Grader grades the lock on the door; Crack Triage knows which doors you already
hold a key to. If `/root/loot/cracktriage/triage.tsv` exists, Grader joins it by
BSSID and flags the APs you already have a crackable handshake for. The join is
optional and only ever pushes a grade toward the top — Grader runs fine on its
own. (See `../../general/crack_triage`.)

## Output

```
/root/loot/grader/
  grades.tsv   grade score bssid essid chan akm cipher pmf wps attacks flags device last beacons
  frames.hex   the raw 802.11 frames it parsed (one hex frame per line), kept for re-grading / debugging
```

Re-grade a capture offline without the radio:

```
GRADER_FRAMES=/root/loot/grader/frames.hex grader.sh x /root/loot/grader 0
```

## Capture

Grader needs a **monitor-mode interface**. It uses `GRADER_IFACE` if set,
otherwise the first monitor interface `iw dev` reports, otherwise `wlan1mon` /
`mon0`. It listens for `GRADER_SECS` seconds (default 25). Hop channels first
(or point it at a busy one) to hear more APs.

## Install

```
tools/install.sh reconnaissance/grader
```

Builds the screen (`src/grader_ui.c`, clang + lld, mips32r2 soft-float,
freestanding) on the shared scaffold `lib/pagerkit/pk_screen.h`, and converts
any `assets/*.png` (e.g. a `splash.png`).

## Files

- `payload.sh`: finds a monitor interface, runs the scan, opens the screen
- `grader.sh`: capture + the RSN/WPA/WPS/RSNX IE parser → `grades.tsv` (pure bash + busybox awk)
- `src/grader_ui.c`: the LIST / detail / KEY screen (pagerkit)

## Status

Firmware 2.1.0. Off-device tests: `tests/grader/run.sh` (13 synthetic beacons,
every grade + the Crack Triage join). **Verified on hardware (2026-12-02):** a
live `tcpdump -xx` capture on `wlan1mon` parses real beacons to the correct
BSSID / SSID / grade, and the screen renders on the panel. Known nit: 5 GHz APs
whose beacon carries no DS-Parameter IE show channel `-` (the channel lives in
the HT/VHT Operation IE; a fallback is on the list).

Authorized use only: your own networks, or an engagement where recon is in scope.
