# AP Dossier

One tap on an access point, everything already known about it. AP Dossier is a
**recon context-menu payload**: select an AP in the Pineapple Recon list and run
it. It captures nothing — it joins, by BSSID, what the firmware and the sibling
payloads have already written, into one screen, a text dossier, and a
self-contained `report.html`.

- **DOSSIER**: the AP's SSID + security grade, BSSID / vendor, channel / freq /
  RSSI / encryption, crypto (AKM, cipher, PMF, WPS), whether a crackable
  handshake is already held, WPS device, flags, and sibling radios.
- **CLIENTS**: the clients of this AP we already hold a captured handshake for
  (from `recon.db`), counted against the firmware's detected total.
- **KEY**: the legend.

## What it joins (each optional, graceful if missing)

| Source | File | Contributes |
|---|---|---|
| **Grader** | `/root/loot/grader/grades.tsv` | grade, AKM/cipher, PMF, WPS, attacks, flags, WPS device |
| **Crack Triage** | `/root/loot/cracktriage/triage.tsv` + `captures.tsv` | whether a crackable handshake is held, its kind, capture count |
| **recon.db** | `/root/recon/recon.db` | AP facts (fills a sparse/standalone run), handshake-confirmed clients, sibling BSSIDs |
| **recon.db + Grader** | both | sibling BSSIDs — nearby APs that share the first 5 octets (same NIC, other SSIDs), merged and deduped |
| **Lure Lab** | `/root/loot/lurelab/results/` | whether this SSID was a bait that caught clients |
| **Pulse** | `/root/loot/pulse/` | presence data exists *(not joined: Pulse salts MACs by design)* |

The dossier is honest about what was present: the `sources` line (screen footer,
text file, HTML footer) names exactly which of the above were found.

## Output

`/root/loot/apdossier/<bssid>/`:
- `report.html` — one self-contained page (no JavaScript, no web server), opens
  offline on the laptop, drops straight into a report. **AP Dossier owns the HTML
  report** for the payload set (Grader stays `.tsv`-only on purpose).
- `dossier.txt` — the same dossier as plain text.
- `dossier.kv` — `key<TAB>value`, what the on-device screen reads.
- `clients.tsv`, `siblings.tsv` — the list views.

Copy to the laptop: `scp -r root@172.16.52.1:/root/loot/apdossier .`

## Environment (recon context menu)

AP Dossier reads the AP fields the firmware exports when an access point is
selected (verified against docs.hak5.org → Recon Payloads): `_RECON_SELECTED_AP_`
`BSSID` / `MAC_ADDRESS`, `SSID`, `OUI`, `CHANNEL`, `FREQ`, `RSSI`,
`ENCRYPTION_TYPE`, `CLIENT_COUNT`, `HIDDEN`, `TIMESTAMP`, `PACKETS`. Run from an
AP's context menu; run standalone (no selection) and it says so and exits.

The engine can be driven by hand too, for testing:
`apdossier.sh <bssid> <out_dir>` with the AP fields and source paths supplied via
`APD_*` / `_RECON_SELECTED_AP_*` env vars (see `tests/ap_dossier/run.sh`).

## recon.db

PineAP's own `/root/recon/recon.db` is read from a **copy** (the live file may be
locked), against its real firmware-2.1.0 schema (`wifi_device`, `ssid`,
`handshake`). AP Dossier:

- resolves the AP's `wifi_device` via `ssid.bssid`, and **fills in AP facts**
  (SSID, channel, signal, freq, packets, first-seen, hidden) when the context
  menu didn't supply them — so it also works on a sparse selection;
- lists **handshake-confirmed clients**: stations that completed a handshake with
  this AP (`handshake.aphash` → `handshake.stahash` → `wifi_device.mac`), shown
  against the firmware's detected client count;
- builds **siblings** from the `ssid` table (every BSSID sharing the first five
  octets), merged with Grader's list and deduped.

A caveat by design: `recon.db` has no persisted "every client of this AP" table,
so the CLIENTS view is the handshake-confirmed subset — real, high-value clients
(you hold a handshake from them), not necessarily the full associated set. The
firmware's live `CLIENT_COUNT` is still shown as the detected total. The queries
are covered off-device by a synthetic db built from the real schema
(`tests/ap_dossier/fixtures/recon_schema.sql`).

## Install

```
tools/install.sh recon/access_point/ap_dossier
```

Builds the screen program (`src/apdossier_ui.c`, clang + lld, mips32r2
soft-float, freestanding). Needs `sqlite3` (ships on the Pager) for the recon.db
parts. A `splash.png` (480×222) in `assets/` is rendered as the splash.

## Status

Firmware 2.1.0. Off-device tests: `tests/ap_dossier/run.sh` (32 assertions, no
real captures) — engine joins, both-sources / env-only / recon.db-wired cases,
field enrichment, handshake-client resolution, sibling merge+dedupe, HTML
well-formedness, and the no-BSSID guard. The recon.db queries run against a
synthetic db built from the real firmware-2.1.0 schema. All three screens render
correctly on the host backend (DOSSIER / CLIENTS / KEY). **Hardware pending:** the
live recon context menu and the screen on the panel.

Its own iris bench colour, so you know which tool you're in: Crack Triage is
cyan, Grader amber, AP Dossier iris. Grade colours stay the shared traffic light.

Authorized use only: your own networks, or an engagement where it is in scope.
