# pager_payloads

Custom payloads for the **Hak5 WiFi Pineapple Pager**, for use on my own
hardware and networks I'm authorized to test.

## Layout

```
payloads/<category>/<name>/        # regular payloads  → /root/payloads/user/<category>/<name>
payloads/recon/access_point/<name>/  # targeted: AP context menu    → /root/payloads/recon/access_point/<name>
payloads/recon/client/<name>/        # targeted: client context menu → /root/payloads/recon/client/<name>
  payload.sh      # the payload (header block + script)
  README.md       # what it does, requirements, tested firmware
  src/, assets/   # optional: freestanding C screen program + splash (built to bin/)
tools/            # shared helpers: build-native.sh (MIPS screen), install.sh (over ssh)
lib/pagerkit/     # header-only drawing kit + shared screen scaffold for the C UIs
```

## Payloads

| Payload | Category | What it does |
|---|---|---|
| [Pulse](payloads/reconnaissance/pulse) | reconnaissance | Pattern-of-life profiler for a site: distinct-device counts per time bucket, day-by-hour heatmap, live dashboard. Aggregate counts only. |
| [Grader](payloads/reconnaissance/grader) | reconnaissance | Grades the security of every nearby AP — crypto, AKM/cipher, PMF, WPS, which attacks apply. |
| [Crack Triage](payloads/general/crack_triage) | general | Triages captured handshakes: which are crackable (PMKID/AUTH/CHAL) and worth GPU time. |
| [Lure Lab](payloads/interception/lure_lab) | interception | Evil-twin / lure experiment harness with a client-connected alert handler. |
| [AP Dossier](payloads/recon/access_point/ap_dossier) | recon / AP context menu | One tap on an AP: joins everything already known about it into a screen + self-contained HTML report. |

## The recon chain: Grader → Crack Triage → AP Dossier

Three of these are built to work as a chain. They split along three different
questions and pass data to each other through shared `.tsv` files keyed by BSSID:

- **Grader** — *how weak is this AP?* Sweeps nearby APs, writes `grades.tsv`.
- **Crack Triage** — *which handshakes I hold are worth cracking?* Scans the loot,
  writes `triage.tsv` / `captures.tsv`.
- **AP Dossier** — *everything about THIS one AP, in one place.* A targeted
  (context-menu) payload that captures nothing and **joins** the two above plus
  PineAP's `recon.db` into one dossier and a shareable `report.html`.

Grader and Crack Triage are producers that run broadly and leave structured files;
AP Dossier is the consumer. That's why the first two stay screen-and-`.tsv` only
and AP Dossier owns the HTML report — reporting is built once, where the whole
picture is. Typical flow: **Grader** (find weak targets) and **Crack Triage**
(find crackable loot) run first, in any order; then **AP Dossier** per AP you care
about, last. Run it on an un-graded / un-captured AP and it still works — it shows
what it has and names the missing sources in the footer.

## Install

```
tools/install.sh <category>/<name> [host]        # e.g. reconnaissance/grader
tools/install.sh recon/access_point/ap_dossier   # targeted payloads route automatically
```

Syntax-checks the `.sh` files, builds any `src/` screen program, then tars the
payload over ssh to the Pager (default `172.16.52.1`). `src/` and `assets/` are
not copied to the device.

## Status

Firmware 2.1.0 (Dec 2026). Each payload's README notes whether it's been run on
hardware. Authorized use only: my own devices and networks I have permission to
test.
