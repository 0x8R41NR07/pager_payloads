# Crack Triage

Which captured handshakes are worth GPU time. Crack Triage reads the
handshakes the firmware already saved (`/root/loot/handshakes`), scores each
network, and shows a best-first list on the Pager. It never cracks or uploads
anything itself.

- **LIST**: every network, best first, with a grade badge, the hash KIND,
  how many hashes and clients, and when it was last seen.
- **detail** (A on a row): BSSID, what the KIND means, flags, the SSID family
  guess, and what to do next.
- **KEY**: the grade legend.

## Grades (what to try first)

| Grade | Meaning |
|---|---|
| **QUICK** | SSID family with a short default keyspace: GPU brute force in minutes |
| **DERIV** | default key derives from the BSSID: hand to KEYSMITH (PR 405) |
| **TRY** | good hash (AUTH / PMKID, or an apless challenge), key unknown: wordlist |
| **MAYBE** | only a client challenge (M1M2); its key may be a wrong guess |
| **LONG** | long random factory key: wordlists only, low odds |
| **NONE** | no crackable hash (WPA3/SAE or incomplete) |

KIND: **AUTH** = full 4-way, the client proved the key · **PMKID** = from the
AP, matches the real key · **CHAL** = client's M2 answer only.
Flags: **apless** = the client used its stored key (a CHAL here is solid),
**nc** = needs nonce-error-correction.

## Output

`/root/loot/cracktriage/`:
- `triage.tsv` — the ranked table
- `best.22000` — one best hash per crackable network, in rank order:
  `hashcat -m 22000 best.22000 <wordlist>`
- `captures.tsv` — every hash seen (time, bssid, client, essid, kind, file)

Copy to the laptop: `scp root@172.16.52.1:/root/loot/cracktriage/best.22000 .`

## families.tsv

SSID-name heuristics that set the family and the default-key class. One per
line: `regex <TAB> label <TAB> class <TAB> note`, first match wins. The class
(QUICK / DERIVE / ISP / WORDS / LONG) drives the grade. These are guesses
about the **name**, not proof of a weak key; verify before spending GPU time.
Edit freely.

## Install

```
tools/install.sh general/crack_triage
```

Builds the screen program (`src/cracktriage_ui.c`, clang + lld, mips32r2
soft-float, freestanding). Needs `hcxpcapngtool` (ships on the Pager) to read
pcaps that have no `.22000` yet; the firmware writes a `.22000` next to most
captures already.

## Status

Firmware 2.1.0. Off-device tests: `tests/crack_triage/run.sh` (synthetic hashes,
no real captures). **Verified on hardware (2026-12-02)** against a real capture
corpus (56 `.22000` + 117 pcap, from an older 1.1.3 Pager): the engine triaged
22 networks, converted all 61 pcaps that lacked a `.22000` via the on-device
hcxpcapngtool (6.3.1), and wrote a 16-line `best.22000`. It classifies from the
hash content, not the firmware's filename: captures the firmware named
`_handshake` that hold only M1/M2 are correctly graded MAYBE (CHAL), and
`_partial` files that hold a real pair are promoted to TRY (AUTH). The screen
renders the real triage correctly. (Real captures are never committed; tests use
synthetic data only.)

Authorized use only: your own networks, or an engagement where cracking is in
scope.
