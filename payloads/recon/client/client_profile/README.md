# Client Profile

One tap on a client, a device profile built from **what it advertises**, not
just its OUI. Client Profile is a **recon context-menu payload**: select a
client (station) in the Pineapple Recon list and run it. It listens briefly for
the client's own probe / association frames, walks their tagged elements
(HT/VHT/HE caps, extended caps, supported rates, vendor IEs), turns that into a
stable capability fingerprint, and names it against **your own labelled
devices**. An unknown fingerprint stays `unknown` — reported with its evidence,
never a made-up OS.

- **PROFILE**: the identity (label, device class, OS guess) with a confidence
  tag, the MAC/OUI, the PHY generation, capability badges (HT/VHT/HE/RSN), the
  named vendor IEs, the fingerprint id, an optional Bluetooth hint, and how the
  frame was captured.
- **EVIDENCE**: the tagged information elements the fingerprint was built from.
- **KEY**: the legend (confidence scale, PHY, caps, privacy note).

## Why it has to listen (no stored source)

The capability IEs are **not stored anywhere on the Pager**. `recon.db` keeps
MACs, signal and probed SSIDs; the handshake captures are beacon + EAPOL only —
none of them carry a client's probe/association requests. So Client Profile
gets the elements from the client's own live frames:

1. a short **passive** capture (monitor mode, filtered to the client's MAC) of
   its probe-request / (re)association-request frames;
2. if that window is empty and the client's current BSSID is known, one optional
   firmware-native deauth **nudge** (`PINEAPPLE_DEAUTH_CLIENT`) to make it
   reassociate, then a second listen;
3. walk the tagged IEs, build the fingerprint, match it against your tables.

## What it does NOT do

It does **not** profile where the owner lives or works from the SSIDs the client
probes for — that is deliberately out of scope (no individual tracking). The
probed-SSID list is never read into the profile. Capability fingerprinting only.

## Labels — you build the table from your own devices

The shipped `labels.tsv` starts **empty on purpose**: fingerprints are
device-specific, so a generic table would just be guesses. You teach it your own
devices with **learn mode** — run the engine while it has just captured a device,
with:

```
CP_LEARN="My iPhone,phone,iOS 18"      # label[,class[,os]]
```

That appends the captured signature to `/root/loot/clientprofile/learned.tsv`
(checked before the shipped seed). Next time that device is profiled it matches
**exact**. Without a match, the heuristic is conservative: a vendor IE (e.g.
Apple) yields a device class, an OS only when it is certain; otherwise `unknown`.

## Output

`/root/loot/clientprofile/<mac>/`:
- `report.html` — one self-contained page (no JavaScript, no web server), opens
  offline on the laptop.
- `profile.txt` — the same card as plain text.
- `profile.kv` — `key<TAB>value`, what the on-device screen reads.
- `evidence.tsv` — `ie_id<TAB>name<TAB>len<TAB>value`, the parsed elements.

Copy to the laptop: `scp -r root@172.16.52.1:/root/loot/clientprofile .`

## Environment (recon context menu)

Client Profile reads the client fields the firmware exports when a station is
selected: `_RECON_SELECTED_CLIENT_MAC_ADDRESS` / `_MAC`, `_OUI`, `_BSSID`,
`_FREQ` / `_FREQUENCY`, `_RSSI`. Run from a client's context menu; run standalone
(no selection) and it says so and exits.

The engine can be driven by hand too, for testing:
`clientprofile.sh <client_mac> <out_dir>`, with capture replaced by a fixture:

```
CP_HEX=<file>    parse this raw single-frame hex instead of capturing
CP_PCAP=<file>   parse this pcap instead of capturing
CP_SUBTYPE=...   fixture subtype (assoc-req|reassoc-req|probe-req)
CP_NUDGE=0       never nudge      CP_BT=0   skip the Bluetooth hint
CP_LABELS / CP_LEARNED   label tables    CP_LEARN=<label[,class[,os]]>  learn
```

## Install

```
tools/install.sh recon/client/client_profile
```

Builds the screen program (`src/clientprofile_ui.c`, clang + lld, mips32r2
soft-float, freestanding). Uses the tools that ship on the Pager — `tcpdump`,
busybox `awk`, `iw` — no tshark or python3 on the device. The monitor interface
defaults to `wlan1mon` (override with `CP_IFACE`); the listen window is 12 s
(`CP_SECS`). The optional Bluetooth hint uses `blue5ctl` (firmware 2.0+) and is
best-effort — it never fails the run.

## Status

Firmware 2.1.0. Off-device tests: `tests/client_profile/run.sh` (25 assertions,
no radio) — the IE parser, the Apple-like / Android-like / legacy-IoT
fingerprints, learn-mode exact match, signature stability, and the honest
no-capture path, all against synthetic hex fixtures (no real captures in the
repo). The IE parser was validated on a real beacon on the device. All three
screens render correctly on the host backend (PROFILE / EVIDENCE / KEY).

Its own jade bench colour, so you know which tool you're in: Crack Triage is
cyan, Grader amber, AP Dossier iris, Client Profile jade.

Authorized use only: your own devices, or an engagement where it is in scope.
