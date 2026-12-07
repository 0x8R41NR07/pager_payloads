# PEEPING TOM HUNTER — User Manual

A field guide to finding hidden wireless cameras with the Hak5 WiFi Pineapple Pager.
Written for real use (e.g. checking a hotel room), not just the lab.

> **What it is:** a *passive* sweep that lists nearby Wi‑Fi and Bluetooth cameras,
> helps you **walk toward** a suspicious one, shows everything on a **phone dashboard**,
> and — only for cameras **you own or are authorised to test** — can run a guarded
> **Resilience** check (deauth → does it drop and recover safely?).

---

## ⚡ Quick start (sweep a room and go)

1. **Turn on Recon** (scanning) on the Pager and wait **1–2 minutes** in the room.
2. Open **Payloads → PEEPING TOM HUNTER**. Let it sweep (~15–20 s).
3. Read the list: **STRONG** + a camera‑looking name = look closely. **MAYBE** = probably a
   router/dashcam. Nothing? Wait longer → **Sweep again**.
4. To pin one down: **Locate a camera** → walk toward **WARMER** (signal closer to 0 dBm).

That's the whole loop. Everything below is the detail — read the section you need.

*(Want it on your phone? See [section 5](#5-the-phone-dashboard) — the phone must be on one
of the Pager's networks first.)*

---

## 1. Before you start

PEEPING TOM HUNTER reads what the Pager's **Recon** has already seen — it does not
scan by itself. So:

1. **Start Recon (PineAP / scanning)** on the Pager and give it **a minute or two**
   in the room to collect nearby networks and devices. The longer it scans, the more
   it finds.
2. *(Optional)* For Bluetooth cameras, turn **Bluetooth on** (Settings → Bluetooth, so
   the `blue5` scanner is running). If it's off, the sweep just skips Bluetooth and
   says so — Wi‑Fi still works.
3. Open **Payloads → PEEPING TOM HUNTER** and run it.

It **transmits nothing** during a normal sweep. (The only thing that ever transmits is
the Resilience test in section 7, and only after you confirm it twice.)

---

## 2. What happens when you launch it

1. **Splash screen** — the crimson eye logo fades in.
2. **"Sweeping for cameras"** — it reads Recon's database and scores every device
   against its camera signature list. On a Pager that's been scanning a while this
   takes **~15–20 seconds** (it's crunching a lot of data — that's normal, not a freeze).
3. **Results** — a short summary in the log, e.g.
   `6 camera candidate(s): 3 strong.` and `Wi‑Fi 5   Bluetooth 1`.
4. **The dashboard address(es)** are printed (see section 5).
5. **The menu** appears. From here you choose what to do.

If it says **"No cameras detected yet"**, let Recon scan a little longer and choose
**Sweep again**.

---

## 3. Reading the results — confidence levels

Every candidate gets a confidence, because not every match is a real camera:

| Label | Means | Trust it? |
|-------|-------|-----------|
| **STRONG** | A named, camera‑only brand matched (its MAC maker *or* a camera SSID like `REOLINK‑xxxx`). | Most likely a real camera. Look closely. |
| **MAYBE** | Camera‑ish but shared — a vendor that also makes routers (e.g. TP‑Link), or a generic word (`ipcam`, `cctv`, `dashcam`). | Could be a camera, could be a router/dashcam. Use judgement + the locator. |
| **WEAK** | A broad hint only, and only shown if something else backs it up. | Weak. Corroborate before believing. |

**Why some routers still appear:** a few camera vendors (TP‑Link especially) also make
Wi‑Fi routers, so a plain router from them shows up as **MAYBE**. That's deliberate —
better an honest "maybe" than a false "camera!". The signature list was tuned against
real‑world data to cut the noise way down, but a busy apartment block will still show a
handful of maybes. **The ones worth your attention are STRONG hits with a camera‑looking
name.**

---

## 4. The menu — every option explained

### ▸ Camera screen
Takes over the Pager's physical display with a full‑screen camera list and a built‑in
locator — no phone needed. Use the Pager's buttons:

| Button | Does |
|--------|------|
| **Up / Down** | Move the selection through the camera list |
| **A** | **Locate** the selected camera (jumps to the signal meter) |
| **Left / Right** | Cycle the three screens: **Found → Locate → Key** |
| **B** | Back (from the meter to the list), or exit the screen |

The three screens:
- **Found** — the camera list with confidence pills and a signal bar each.
- **Locate** — a big signal meter for the camera you picked (see section 6).
- **Key** — a legend reminding you what the colours and caveats mean.

### ▸ Locate a camera
Pick a camera from a list, and the Pager starts **sampling that one camera's signal
once a second** so you can walk toward it. It opens the Locate meter on the panel
automatically. See **section 6** for how to actually find it. When you leave the screen,
sampling stops.

### ▸ Resilience test (own cams)
A **guarded, authorised‑only** test that deauthenticates **one** camera you own to see
whether it drops offline and how fast it recovers. It **transmits**. It asks you to
confirm **twice**. Full details and safety in **section 7**.

### ▸ Show dashboard (QR)
Brings up the **phone dashboard** and shows a QR code / web address for it. See
**section 5** — including why the QR might not load and what to do about it.

### ▸ Sweep again
Runs another passive sweep. Do this after Recon has had more time, or after you've
moved to a new room.

### ▸ Turn dashboard off
Stops the little web server. (It's fine to leave it on; this is just for tidiness.)

### ▸ Exit
Leaves the payload. Any locate sampling is stopped and the screen is released.

---

## 5. The phone dashboard

The dashboard is a **mobile‑first web page** served by the Pager. It shows the same
camera list, a bigger locator with a **map**, and a live **signal meter** — much nicer
on a phone than the tiny panel.

### Reaching it (important)
The Pager serves the page on **port 8053 on every network it's connected to**. Your
phone can only open it if the **phone is on one of the Pager's networks**:

- **Over USB to a computer:** open `http://172.16.52.1:8053/` **on that computer**.
  A phone *cannot* reach `172.16.52.1` — that address only exists on the USB cable.
- **On a phone, in the field:** you need the phone and Pager on the same Wi‑Fi. Either:
  - **Enable the Pager's management Wi‑Fi** (Pager → Settings → Networking), **join it
    with your phone**, then open `http://172.16.52.1:8053/`; **or**
  - **Connect the Pager to your phone's hotspot**, then open the **non‑USB address** the
    payload prints (it lists a URL for every network it's on).

If only the USB address is up, the payload tells you so instead of showing a QR your
phone can't reach — that's expected, not a failure.

### The dashboard views
- **Radar** *(the view it opens on)* — a live overview of **all** the Wi‑Fi cameras at once.
  **You** are the dot in the centre; each camera sits on the rings around you, placed by
  **signal strength** — closer to the middle = stronger = nearer you. The dots refresh every
  few seconds as Recon re‑scans each channel, so you watch them drift in and out as you move.
  **Tap any dot** to jump straight to the Locate meter for that one camera.
  Two honest limits: the ring distance is **signal, not compass direction** (a single antenna
  can't tell you *which way*, only *how strong*), and these readings come from Recon's database,
  so they update every few seconds — a bit slower and jerkier than the channel‑locked Locate
  meter. (Bluetooth cameras aren't on the radar — it's Wi‑Fi only; they're still on Found/Locate.)
- **Found** — cards for each camera: vendor, confidence, band/channel, signal, name.
- **Locate** — pick a camera and you get a **big dBm number**, a **warmer/colder**
  indicator, a **peak** marker, and a little live graph. Walk around and watch it climb.
- **Walk‑and‑tag map** — a room grid (3×3 up to 6×6). Stand in a spot, **tap the matching
  cell**, and it colours that cell with the signal there. Walk the room tapping cells; the
  hottest cell (📷) is closest to the camera. This is the practical way to pin down *where*
  in a room something is.
- **Demo** — a one‑tap demo mode so you can see the meter and map working without a Pager
  (handy for learning the interface).

The page refreshes itself (camera list every few seconds, the meter about once a second).

---

## 6. How to actually locate a camera

Radio can't give an exact X‑Y position from one receiver — but **signal gets stronger as
you get closer**, and that's enough. The workflow:

1. From **Locate a camera** (panel) or the dashboard **Locate** view, pick your suspect.
2. Watch the **dBm** number. Closer to **0** = stronger = closer. (−40 is very close,
   −85 is far.) The meter also just says **WARMER** / **COLDER** as you move.
3. **Walk slowly.** Sweep the room. Head toward "warmer". The **peak** marker remembers
   the strongest reading you've hit.
4. **Narrow it down with the walk‑and‑tag map** (dashboard): tap the cell for each spot
   you stand in; the grid colours in and the hottest cell flags the corner/shelf/vent to
   inspect by hand.
5. **Crude direction trick:** your body blocks Wi‑Fi a little. Stand still and slowly turn
   around; the reading dips when your body is *between* you and the camera, so the camera
   is roughly **behind you** at the lowest point.

> Then **look**: the radio points you to a corner; your eyes (and the old lens‑glint /
> IR‑flashlight trick) do the final find.

---

## 7. Resilience test (own cameras only)

**What it's for:** to check that a camera **you own** fails safe — if someone deauths it,
does it drop and then recover, or does it silently stay down? It's a resilience/robustness
check, not an attack tool.

**It TRANSMITS** deauthentication frames at **one** target for a short, bounded window
(about 10 seconds, capped at 30), then restores the radio. Use it **only** on a camera you
own or have written permission to test. Never on anyone else's device, and never to keep a
camera offline.

**How it runs:**
1. Menu → **Resilience test (own cams)**.
2. **Confirm #1** — an authorisation warning. (Cancel to back out.)
3. **Pick the camera** from the Wi‑Fi list. (Bluetooth cameras can't be deauthed and
   aren't offered.)
4. **Confirm #2** — now naming the exact target MAC.
5. It finds the camera's access point, locks the channel, measures a baseline, deauths for
   the window, then listens for recovery and reports:
   - **dropped: yes / no / unknown** — did it fall off the air?
   - **recovered: yes / no**, and **recovery_s** — how many seconds to come back.

**Reading it:**
- *dropped yes, recovered quickly* → normal, healthy behaviour.
- *dropped no ("shrugged it off")* → the camera resisted — good resilience, or it has
  management‑frame protection (PMF).
- Whether the camera **alerted you** (push notification etc.) is only visible **in the
  camera's own app**, not over the air — check there too.

---

## 8. Honest limits (please read)

- **Radio‑active cameras only.** It finds cameras that are *transmitting* — streaming,
  doing cloud check‑ins, or advertising over Bluetooth. A camera recording to a local SD
  card **with its radios off is invisible** to any RF sweep. A lens‑glint / IR‑flashlight
  sweep still earns its place for those.
- **Wired cameras are invisible too** (PoE/ethernet cameras, and USB webcams in laptops) —
  they put nothing on the air.
- **Location is relative, not GPS.** One receiver can't triangulate; it guides you by
  "warmer/colder", not coordinates.
- **Maybes happen.** Vendors that also make routers, and generic names, land in MAYBE on
  purpose. Trust STRONG + a camera‑looking name first.
- **Authorised use only** — your own devices and places you have permission to test.

---

## 9. Troubleshooting

| Symptom | Likely cause → fix |
|---------|--------------------|
| **"No cameras detected yet"** | Recon hasn't collected enough. Let it scan longer, then **Sweep again**. |
| **Sweep seems to hang on the spinner** | It's crunching a large Recon database; give it ~15–20 s. (If it truly never finishes, exit and relaunch.) |
| **QR won't load / page won't open on phone** | Your phone isn't on a Pager network. See **section 5** — enable the management Wi‑Fi and join it, or use the USB address on a computer. |
| **"Bluetooth skipped"** | `blue5` isn't running. Turn Bluetooth on in the Pager's Settings, then **Sweep again**. |
| **A router shows as a camera** | Expect the occasional **MAYBE** from router‑making vendors; that's honest, not a bug. Focus on **STRONG**. |
| **Locate meter shows nothing** | The target may be quiet right now (not transmitting). Wait, or pick a camera that's actively streaming. |

---

*PEEPING TOM HUNTER — passive wireless‑camera finder for the WiFi Pineapple Pager.
Reconnaissance payload. Authorised / own‑premises use only.*
