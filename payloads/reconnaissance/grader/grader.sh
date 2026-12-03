#!/bin/bash
# Grader engine: a passive per-AP security grade from beacon/probe-response IEs.
#
#   grader.sh [iface] [out_dir] [seconds] [triage.tsv]
#
# Listens on a monitor interface, parses the RSN / WPA1 / WPS / RSNX information
# elements of every beacon and probe response, and grades each BSSID in plain
# words. Nothing is transmitted. Writes to <out_dir>:
#
#   grades.tsv   one line per BSSID, worst first:
#                grade score bssid essid chan akm cipher pmf wps attacks flags device last beacons
#   frames.hex   the raw 802.11 frames it parsed (one hex frame per line), kept
#                so a run can be re-graded offline and for debugging.
#
# grade (plain words, worst-sounding = worst posture):
#   TOUGH   WPA3-SAE, PMF required, no WPS        - nothing practical
#   SOLID   WPA3/WPA2 transition, PMF required    - needs an active downgrade
#   FAIR    WPA2-PSK, PMF required, no WPS
#   WEAK    WPA2-PSK, no PMF, or TKIP             - deauth + capture is easy
#   FLIMSY  WPS enabled and unlocked             - Pixie-Dust / PIN can pop it
#   OPEN    open or WEP                           - no real protection
# flags: HASH = Crack Triage already has a crackable handshake for this BSSID
#        (floats it to the top); TRANS = WPA2/WPA3 transition; RSNX = RSNX IE.
#
# The grade is read only from the beacon. The HASH flag is the one thing Grader
# borrows from Crack Triage (its triage.tsv, joined by bssid); it only ever
# pushes a grade toward the top, never improves one.
#
# Test / offline: set GRADER_FRAMES=<file of hex frames> to skip the capture,
# and GRADER_TRIAGE=<triage.tsv> to point the join elsewhere.

IFACE=${1:-wlan1mon}
OUT=${2:-/root/loot/grader}
SECS=${3:-30}
TRIAGE=${4:-/root/loot/cracktriage/triage.tsv}
export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"
mkdir -p "$OUT"
NOW=$(date +%s)
TR="${GRADER_TRIAGE:-$TRIAGE}"
HEX="$OUT/frames.hex"

# 1. collect frames as one 802.11 hex frame per line
if [ -n "${GRADER_FRAMES:-}" ]; then
    cp "$GRADER_FRAMES" "$HEX"
else
    : > "$HEX"
    if command -v tcpdump >/dev/null 2>&1; then
        # beacons + probe responses, packet bytes in hex. -xx includes the
        # link-layer (radiotap) header, so each dump starts at radiotap and the
        # 802.11 MAC header (and its BSSID) is present; the parser skips the
        # radiotap header. (Plain -x omits the whole 802.11 header, BSSID and
        # all, leaving only the beacon body.)
        timeout "$SECS" tcpdump -i "$IFACE" -s 512 -xx -nn \
            'type mgt and (subtype beacon or subtype probe-resp)' 2>/dev/null \
        | awk '
            /^[0-9]/      { if (hex != "") print hex; hex = ""; next }   # packet header line
            /^[ \t]*0x/   { sub(/^[ \t]*0x[0-9a-fA-F]+:[ \t]*/, ""); gsub(/[ \t]/, ""); hex = hex tolower($0) }
            END           { if (hex != "") print hex }
        ' > "$HEX"
    fi
fi

# 2. grade every BSSID. The triage.tsv (bssid in col 3) is read first for the
# HASH join; then the frames.
touch "$TR" "$HEX"
awk -v OFS='\t' -v now="$NOW" '
function hx(c) { return index("0123456789abcdef", c) - 1 }
function hb(h, i) { return hx(substr(h, 2 * i + 1, 1)) * 16 + hx(substr(h, 2 * i + 2, 1)) }
function le16(h, o) { return hb(h, o) + hb(h, o + 1) * 256 }
function be16(h, o) { return hb(h, o) * 256 + hb(h, o + 1) }
function mac(h, o,   s, i) { s = ""; for (i = 0; i < 6; i++) s = s substr(h, 2 * (o + i) + 1, 2); return s }
function ssidstr(h, o, n,   s, i, c) {
    s = ""
    for (i = 0; i < n; i++) { c = hb(h, o + i); s = s ((c < 32 || c > 126) ? "?" : sprintf("%c", c)) }
    return s
}

# ---- triage.tsv: bssid -> has a crackable hash (grade != NONE), and its class
FILENAME == trfile {
    if ($3 != "" && $1 != "NONE" && $1 != "grade") { hash[$3] = 1; hcls[$3] = $9 }
    next
}

# ---- each line is one 802.11 frame in hex  (FC_BEACON=128, FC_PROBERESP=80)
{
    h = tolower($0); L = int(length(h) / 2)
    if (L < 36) next
    fc = hb(h, 0); s = 0
    if (fc != 128 && fc != 80) { s = le16(h, 2); fc = (s + 36 <= L) ? hb(h, s) : 0 }       # skip radiotap
    if (fc != 128 && fc != 80) next                                                        # not beacon/probe-resp
    if (s + 36 > L) next
    b = mac(h, s + 16)                                                                     # addr3 = BSSID
    body = s + 24
    cap = le16(h, body + 10); priv = int(cap / 16) % 2
    # defaults for this frame
    f_ssid = ""; f_chan = 0
    f_rsn = 0; f_psk = 0; f_sae = 0; f_1x = 0; f_owe = 0; f_ftpsk = 0
    f_ccmp = 0; f_tkip = 0; f_gcmp = 0; f_wep = 0; f_mfpr = 0; f_mfpc = 0
    f_wpa1 = 0; f_wps = 0; f_wlock = 0; f_rsnx = 0; f_dev = ""

    p = body + 12
    while (p + 2 <= L) {
        tag = hb(h, p); ln = hb(h, p + 1); d = p + 2
        if (d + ln > L) break
        if (tag == 0) { f_ssid = ssidstr(h, d, ln) }
        else if (tag == 3 && ln >= 1) { f_chan = hb(h, d) }
        else if (tag == 61 && ln >= 1 && f_chan == 0) { f_chan = hb(h, d) }   # HT Operation: primary channel (5 GHz often omits the DS tag)
        else if (tag == 48 && ln >= 8) {                       # RSN
            f_rsn = 1
            g4 = hb(h, d + 5)                                   # group cipher suite type (OUI 00:0f:ac)
            if (g4 == 2) f_tkip = 1; else if (g4 == 4) f_ccmp = 1; else if (g4 == 8) f_gcmp = 1; else if (g4 == 1 || g4 == 5) f_wep = 1
            pc = le16(h, d + 6); po = d + 8; i = 0
            while (i < pc && po + 4 <= d + ln) { t = hb(h, po + 3); if (t == 2) f_tkip = 1; else if (t == 4) f_ccmp = 1; else if (t == 8) f_gcmp = 1; po += 4; i++ }
            ao = po; ac = (ao + 2 <= d + ln) ? le16(h, ao) : 0; ao += 2; i = 0
            while (i < ac && ao + 4 <= d + ln) {
                t = hb(h, ao + 3)
                if (t == 2 || t == 6) f_psk = 1
                else if (t == 8 || t == 9) f_sae = 1
                else if (t == 4) { f_psk = 1; f_ftpsk = 1 }
                else if (t == 18) f_owe = 1
                else if (t == 1 || t == 3 || t == 5 || t == 11 || t == 12) f_1x = 1
                ao += 4; i++
            }
            if (ao + 2 <= d + ln) { rc = le16(h, ao); f_mfpr = int(rc / 64) % 2; f_mfpc = int(rc / 128) % 2 }
        }
        else if (tag == 221 && ln >= 4) {                      # vendor-specific
            oui = mac(h, d); oui = substr(oui, 1, 6); vt = hb(h, d + 3)
            if (oui == "0050f2" && vt == 1) f_wpa1 = 1
            else if (oui == "0050f2" && vt == 4) {             # WPS
                f_wps = 1
                q = d + 4
                while (q + 4 <= d + ln) {                       # BE TLV attributes (type2 len2 val)
                    at = be16(h, q); al = be16(h, q + 2); av = q + 4
                    if (av + al > d + ln) break
                    if (at == 4183 && al >= 1) f_wlock = hb(h, av)                         # 0x1057 AP Setup Locked
                    else if ((at == 4129 || at == 4131 || at == 4113) && al > 0) {          # 0x1021 mfr / 0x1023 model / 0x1011 dev name
                        if (f_dev != "") f_dev = f_dev " "
                        f_dev = f_dev ssidstr(h, av, al > 24 ? 24 : al)
                    }
                    q = av + al
                }
            }
        }
        else if (tag == 244) f_rsnx = 1                        # RSNX
        p = d + ln
    }

    # merge into the per-BSSID record (OR booleans; take RSN fields from an RSN frame)
    if (!(b in seen)) { seen[b] = 1; order[++n] = b; ess[b] = "" }
    cnt[b]++
    last[b] = now
    if (f_ssid != "" && (ess[b] == "" || ess[b] == "?")) ess[b] = f_ssid
    if (f_chan) chan[b] = f_chan
    privb[b] = privb[b] || priv
    if (f_rsn && !rsn[b]) {
        rsn[b] = 1
        psk[b] = f_psk; sae[b] = f_sae; x1[b] = f_1x; owe[b] = f_owe; ftpsk[b] = f_ftpsk
        ccmp[b] = f_ccmp; tkip[b] = f_tkip; gcmp[b] = f_gcmp
        mfpr[b] = f_mfpr; mfpc[b] = f_mfpc
    }
    wpa1[b] = wpa1[b] || f_wpa1
    if (f_wps) { wps[b] = 1; wlock[b] = f_wlock }
    rsnx[b] = rsnx[b] || f_rsnx
    if (f_dev != "" && dev[b] == "") dev[b] = f_dev
}

END {
    for (k = 1; k <= n; k++) {
        b = order[k]
        hr = rsn[b]; isopen = (!privb[b] && !hr && !wpa1[b]); iswep = (privb[b] && !hr && !wpa1[b])
        wpsopen = (wps[b] && !wlock[b])

        # akm label
        if (hr && sae[b] && psk[b]) akm = "PSK+SAE"
        else if (hr && sae[b]) akm = "SAE"
        else if (hr && owe[b]) akm = "OWE"
        else if (hr && psk[b]) akm = "PSK"
        else if (hr && x1[b]) akm = "802.1X"
        else if (wpa1[b]) akm = "WPA"
        else if (iswep) akm = "WEP"
        else if (isopen) akm = "open"
        else akm = "?"

        # cipher label
        cip = ""
        if (ccmp[b] && tkip[b]) cip = "CCMP+TKIP"
        else if (gcmp[b]) cip = "GCMP"
        else if (ccmp[b]) cip = "CCMP"
        else if (tkip[b]) cip = "TKIP"
        else if (wpa1[b] && !hr) cip = "TKIP"
        else if (iswep) cip = "WEP"
        else cip = "-"

        pmf = !hr ? "-" : (mfpr[b] ? "req" : (mfpc[b] ? "opt" : "no"))
        wpslab = !wps[b] ? "-" : (wlock[b] ? "lock" : "OPEN")

        trans = (hr && sae[b] && psk[b])
        tkany = (tkip[b] || (wpa1[b] && !hr))

        # grade + base score (worst first)
        if (isopen || iswep)            { g = "OPEN";   sc = 800 }
        else if (wpsopen)               { g = "FLIMSY"; sc = 820 }
        else if (trans)                 { g = mfpr[b] ? "SOLID" : "WEAK"; sc = mfpr[b] ? 300 : 700 }
        else if (hr && sae[b] && !psk[b]) { g = mfpr[b] ? "TOUGH" : "SOLID"; sc = mfpr[b] ? 150 : 300 }
        else if (hr && psk[b] && !sae[b]) { if (!mfpr[b] || tkany) { g = "WEAK"; sc = 700 } else { g = "FAIR"; sc = 500 } }
        else if (hr && x1[b])           { g = mfpr[b] ? "SOLID" : "FAIR"; sc = mfpr[b] ? 320 : 520 }
        else if (wpa1[b] && !hr)        { g = "WEAK";   sc = 700 }
        else                            { g = "FAIR";   sc = 500 }

        # attacks that apply
        att = ""
        if (isopen) att = "open-join"
        else if (iswep) att = "wep-crack"
        else {
            if (wpsopen) att = "wps-pixie,wps-pin"
            if (trans) att = att (att ? "," : "") "downgrade"
            if (hr && psk[b] && !mfpr[b]) att = att (att ? "," : "") "deauth,capture"
            if (tkany) att = att (att ? "," : "") "tkip"
        }

        # HASH join from Crack Triage
        fl = ""
        if (b in hash) {
            fl = "HASH"; sc += 250
            att = att (att ? "," : "") (hcls[b] == "DERIVE" ? "keysmith" : "hashcat")
        }
        if (trans) fl = fl (fl ? " " : "") "TRANS"
        if (rsnx[b]) fl = fl (fl ? " " : "") "RSNX"
        if (att == "") att = "-"
        if (fl == "") fl = "-"

        es = (ess[b] == "" ? "?" : ess[b])
        printf "%09d\t%s\t%d\t%s\t%s\t%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%d\n", \
               sc, g, sc, b, es, chan[b] + 0, akm, cip, pmf, wpslab, att, fl, (dev[b] == "" ? "-" : dev[b]), last[b], cnt[b]
    }
}
' trfile="$TR" "$TR" "$HEX" | sort -r | cut -f2- > "$OUT/grades.tsv"
