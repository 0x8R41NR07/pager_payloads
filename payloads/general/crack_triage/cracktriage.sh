#!/bin/bash
# Crack Triage engine: which captured handshakes are worth GPU time.
#
#   cracktriage.sh <handshake_dir> <out_dir> <families.tsv>
#
# Reads every *.22000 file under <handshake_dir> (the firmware writes one next
# to each capture), converts pcaps that have none with hcxpcapngtool (cached in
# <out_dir>/conv/), and ranks the networks. Writes to <out_dir>:
#
#   triage.tsv    one line per network, best first:
#                 grade score bssid essid kind hashes clients family class note last flags
#   captures.tsv  one line per hash: epoch bssid client essid kind file
#   best.22000    the best hash of every crackable network, in rank order:
#                 hashcat -m 22000 best.22000 <wordlist>
#
# kind (from the hash line, see hcxtools' 22000 format):
#   AUTH   EAPOL, message pair M1M4/M2M3/M3M4: the client proved the password
#   PMKID  PMKID from the AP: always matches the AP's real password
#   CHAL   EAPOL M1M2 only: the client's answer, its password may be wrong
#   NONE   capture without a crackable hash (WPA3/SAE, incomplete, ...)
# flags: nc = nonce-error-corrections needed, apless = M2 to the Pager's own
#   AP (client used its stored key), so a CHAL from there is solid.
#
# grade (first match wins):
#   NONE   no crackable hash
#   QUICK  family with a short default keyspace (minutes on a GPU)
#   DERIV  family whose default key follows from the BSSID (use KEYSMITH)
#   TRY    good hash (AUTH/PMKID, or CHAL from the Pager's AP), unknown password
#   MAYBE  CHAL only: the password in it may be a wrong attempt
#   LONG   family with a long random default key: wordlists only
#
# families.tsv: regex (ERE, matched against the lower-case SSID) \t label \t
#   class (QUICK|DERIVE|WORDS|ISP|LONG) \t note. Edit it; first match wins.

HS_DIR=${1:-/root/loot/handshakes}
OUT=${2:-/root/loot/cracktriage}
FAM=${3:-$(dirname "$0")/families.tsv}
export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"
mkdir -p "$OUT/conv"

mtime() { date -r "$1" +%s 2>/dev/null || date +%s; }

# 1. every hash line with its file's time: epoch \t file \t line
: > "$OUT/lines.tmp"
: > "$OUT/nohash.tmp"
if [ -d "$HS_DIR" ]; then
    find "$HS_DIR" -type f -name '*.22000' 2>/dev/null | while IFS= read -r f; do
        t=$(mtime "$f")
        grep '^WPA\*' "$f" 2>/dev/null | while IFS= read -r l; do printf '%s\t%s\t%s\n' "$t" "$f" "$l"; done
    done >> "$OUT/lines.tmp"
    # pcaps the firmware didn't convert: convert once, remember empty results
    find "$HS_DIR" -type f \( -name '*.pcap' -o -name '*.pcapng' \) 2>/dev/null | while IFS= read -r p; do
        base=${p%.*}
        [ -f "$base.22000" ] && continue
        c="$OUT/conv/$(printf '%s' "$p" | md5sum | cut -c1-16).22000"
        if [ ! -e "$c" ] && command -v hcxpcapngtool >/dev/null 2>&1; then
            timeout 20 hcxpcapngtool -o "$c" "$p" >/dev/null 2>&1
            [ -e "$c" ] || : > "$c"
        fi
        t=$(mtime "$p")
        if [ -s "$c" ]; then
            grep '^WPA\*' "$c" | while IFS= read -r l; do printf '%s\t%s\t%s\n' "$t" "$p" "$l"; done >> "$OUT/lines.tmp"
        else
            # no hash: name it after the beacon in the pcap, if any
            s=$(tcpdump -r "$p" -e -I -s 256 2>/dev/null | sed -n 's/.*Beacon (\([^)]*\)).*/\1/p' | head -n 1)
            printf '%s\t%s\t%s\t%s\n' "$t" "$p" "?" "${s:-?}" >> "$OUT/nohash.tmp"
        fi
    done
fi

# 2. judge every network. awk tags each output line (CAP / RANK) on stdout and
# we split it below: busybox awk duplicates an in-awk "print > file" to stdout,
# so we avoid file redirection inside awk.
touch "$FAM"
awk -F'\t' -v OFS='\t' '
function hexval(c) { return index("0123456789abcdef", tolower(c)) - 1 }
function unhex(h,    s, i, n) {
    s = ""
    for (i = 1; i + 1 <= length(h); i += 2) {
        n = hexval(substr(h, i, 1)) * 16 + hexval(substr(h, i + 1, 1))
        s = s ((n < 32 || n == 127) ? "?" : sprintf("%c", n))
    }
    return s
}
function family(essid,    i, e) {
    e = tolower(essid)
    for (i = 1; i <= nf; i++) if (e ~ fre[i]) return i
    return 0
}
FNR == NR {
    if ($0 ~ /^#/ || $1 == "") next
    nf++; fre[nf] = $1; flab[nf] = $2; fcls[nf] = $3; fnote[nf] = $4; next
}
FILENAME ~ /nohash.tmp$/ {
    b = ("?" $2)                          # unknown BSSID: one entry per pcap
    if (!(b in seen)) { seen[b] = 1; ap[++na] = b; best[b] = -1 }
    ess[b] = $4; if ($1 > last[b]) last[b] = $1
    print "CAP", $1, b, "?", $4, "NONE", $2
    next
}
{
    # epoch \t file \t WPA*TT*PMKID|MIC*MAC_AP*MAC_CLIENT*ESSID*ANONCE*EAPOL*MESSAGEPAIR
    n = split($3, h, "*")
    if (n < 6) next
    b = tolower(h[4]); c = tolower(h[5]); e = unhex(h[6])
    flags = ""
    if (h[2] == "01") { kind = "PMKID"; q = 3 }
    else {
        mp = (n >= 9 && h[9] != "") ? hexval(substr(h[9], 1, 1)) * 16 + hexval(substr(h[9], 2, 1)) : 0
        pair = mp % 8
        apless = int(mp / 16) % 2; ncf = int(mp / 128) % 2
        if (pair == 0) { kind = "CHAL"; q = apless ? 2 : 1 } else { kind = "AUTH"; q = 4 }
        if (apless) flags = flags "apless "
        if (ncf) { flags = flags "nc "; q -= 0.5 }
    }
    if (!(b in seen)) { seen[b] = 1; ap[++na] = b; best[b] = -1 }
    if (e != "") ess[b] = e
    nh[b]++
    if (!((b, c) in cl)) { cl[b, c] = 1; ncl[b]++ }
    if ($1 > last[b]) last[b] = $1
    if (q > best[b]) { best[b] = q; bkind[b] = kind; bline[b] = $3; bflags[b] = flags }
    print "CAP", $1, b, c, e, kind, $2
}
END {
    for (i = 1; i <= na; i++) {
        b = ap[i]; f = family(ess[b]); cls = f ? fcls[f] : ""
        k = (best[b] < 0) ? "NONE" : bkind[b]; q = best[b]
        if (k == "NONE") { g = "NONE"; s = 0 }
        else if (cls == "QUICK") { g = "QUICK"; s = 900 }
        else if (cls == "DERIVE") { g = "DERIV"; s = 800 }
        else if (cls == "LONG") { g = "LONG"; s = 200 }
        else if (q >= 2) { g = "TRY"; s = 600 + (cls == "WORDS" ? 50 : 0) + (cls == "ISP" ? 20 : 0) }
        else { g = "MAYBE"; s = 400 }
        s += q * 10 + (ncl[b] > 3 ? 3 : ncl[b])
        bb = b; sub(/^\?.*/, "?", bb)
        print "RANK", g, s, bb, (ess[b] == "" ? "?" : ess[b]), k, nh[b] + 0, ncl[b] + 0, \
              (f ? flab[f] : ""), cls, (f ? fnote[f] : ""), last[b], bflags[b], bline[b]
    }
}' "$FAM" "$OUT/nohash.tmp" "$OUT/lines.tmp" > "$OUT/tagged.tmp"

# split the tagged stream
grep '^CAP' "$OUT/tagged.tmp" | cut -f2- | sort -n > "$OUT/captures.tsv"
grep '^RANK' "$OUT/tagged.tmp" | cut -f2- > "$OUT/rank.tmp"
touch "$OUT/rank.tmp" "$OUT/captures.tsv"

# 3. rank: zero-padded key + plain reverse sort (busybox sort + spaces, see Lure Lab)
awk -F'\t' '{ printf "%06d%012d\t%s\n", $2, $11, $0 }' "$OUT/rank.tmp" | sort -r | cut -f2- > "$OUT/ranked.tmp"
cut -f1-12 "$OUT/ranked.tmp" > "$OUT/triage.tsv"
awk -F'\t' '$1 != "NONE" && $13 != "" { print $13 }' "$OUT/ranked.tmp" > "$OUT/best.22000"
rm -f "$OUT/lines.tmp" "$OUT/nohash.tmp" "$OUT/rank.tmp" "$OUT/ranked.tmp" "$OUT/tagged.tmp"
