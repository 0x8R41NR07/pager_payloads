#!/bin/bash
# apdossier.sh - build one access point's dossier from everything already known.
#
#   apdossier.sh <bssid> <out_dir>
#
# AP Dossier is a *consumer*: it does not capture. For the one BSSID it is given
# it joins, by BSSID, whatever the firmware and the sibling payloads have already
# written, and renders into <out_dir>:
#
#   dossier.kv    key<TAB>value, one per line        (the on-device screen reads this)
#   dossier.txt   the same, as a plain-text dossier  (drops straight into a report)
#   report.html   one self-contained page, no JS, no server, opens offline
#   clients.tsv   mac<TAB>via, one client per line   (CLIENTS screen; from recon.db)
#   siblings.tsv  bssid<TAB>ssid, sibling radios      (same hardware, other SSIDs)
#
# Descriptive fields for the AP come from the recon context-menu environment
# (verified names, docs.hak5.org -> Recon Payloads): _RECON_SELECTED_AP_SSID,
# _RECON_SELECTED_AP_BSSID / _MAC_ADDRESS, _OUI, _CHANNEL, _FREQ, _RSSI,
# _ENCRYPTION_TYPE, _CLIENT_COUNT, _HIDDEN, _TIMESTAMP, _PACKETS. They can be
# overridden on the command line for off-device tests (see tests/ap_dossier).
#
# Sources, each optional and joined only if present (never fatal if missing):
#   Grader       grades.tsv    grade / crypto / PMF / WPS / attacks / flags
#   Crack Triage triage.tsv    whether a crackable handshake is already held
#                captures.tsv  how many hashes, and the best kind
#   recon.db     AP facts, handshake-confirmed clients, sibling BSSIDs on the NIC
#   Lure Lab     results/      whether this SSID was a bait that caught clients
#   Pulse        presence       (best effort; Pulse salts device MACs by design)
#
# Authorized use only: your own networks, or an engagement where it is in scope.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

BSSID_IN=${1:-${_RECON_SELECTED_AP_BSSID:-${_RECON_SELECTED_AP_MAC_ADDRESS:-}}}
OUT=${2:-/root/loot/apdossier}

# --- source paths (override via env for tests) -------------------------------
GRADES=${APD_GRADES:-/root/loot/grader/grades.tsv}
TRIAGE=${APD_TRIAGE:-/root/loot/cracktriage/triage.tsv}
CAPTURES=${APD_CAPTURES:-/root/loot/cracktriage/captures.tsv}
RECONDB=${APD_RECONDB:-/root/recon/recon.db}
LUREDIR=${APD_LURE:-/root/loot/lurelab/results}
PULSEDIR=${APD_PULSE:-/root/loot/pulse}

# --- AP descriptive fields from the recon context menu (env), arg-overridable -
SSID=${APD_SSID:-${_RECON_SELECTED_AP_SSID:-}}
OUI=${APD_OUI:-${_RECON_SELECTED_AP_OUI:-}}
CHAN=${APD_CHAN:-${_RECON_SELECTED_AP_CHANNEL:-}}
FREQ=${APD_FREQ:-${_RECON_SELECTED_AP_FREQ:-}}
RSSI=${APD_RSSI:-${_RECON_SELECTED_AP_RSSI:-}}
ENC=${APD_ENC:-${_RECON_SELECTED_AP_ENCRYPTION_TYPE:-}}
CLIENTS=${APD_CLIENTS:-${_RECON_SELECTED_AP_CLIENT_COUNT:-}}
HIDDEN=${APD_HIDDEN:-${_RECON_SELECTED_AP_HIDDEN:-}}
FIRSTSEEN=${APD_FIRSTSEEN:-${_RECON_SELECTED_AP_TIMESTAMP:-}}
PACKETS=${APD_PACKETS:-${_RECON_SELECTED_AP_PACKETS:-}}

if [ -z "$BSSID_IN" ]; then
    echo "apdossier.sh: no BSSID (pass one, or run from an AP's recon context menu)" >&2
    exit 2
fi

# 12-hex lowercase, no separators - the form Grader and Crack Triage store.
norm() { printf '%s' "$1" | tr 'A-F' 'a-f' | tr -cd '0-9a-f'; }
BN=$(norm "$BSSID_IN")
BC=$(printf '%s' "$BN" | sed 's/../&:/g; s/:$//')
PFX=${BN%??}

mkdir -p "$OUT"
KV="$OUT/dossier.kv"; : > "$KV"
CLI="$OUT/clients.tsv"; : > "$CLI"
SIB="$OUT/siblings.tsv"; : > "$SIB"
kv() { printf '%s\t%s\n' "$1" "$2" >> "$KV"; }

SOURCES=""
add_source() { case " $SOURCES " in *" $1 "*) ;; *) SOURCES="$SOURCES${SOURCES:+,}$1";; esac; }

# ---------------------------------------------------------------------------
# recon.db: query a read-only copy (PineAP may hold the live file).
# Resolve the AP's wifi_device hash first; everything else keys off it.
# ---------------------------------------------------------------------------
RDB=""; APH=""; RECON_OK=0; RECON_CLIENTS=0; RECON_HS=0
if [ -f "$RECONDB" ] && command -v sqlite3 >/dev/null 2>&1; then
    RDB="$OUT/.recon.copy.db"
    cp "$RECONDB" "$RDB" 2>/dev/null || RDB=""
fi
sq() { [ -n "$RDB" ] && sqlite3 "$RDB" "$1" 2>/dev/null; }
if [ -n "$RDB" ]; then
    APH=$(sq "SELECT wifi_device FROM ssid WHERE lower(replace(bssid,':',''))='$BN' LIMIT 1;")
    if [ -n "$APH" ]; then
        RECON_OK=1; add_source recondb
        beaconq="FROM ssid WHERE wifi_device=$APH AND type=8 ORDER BY time DESC LIMIT 1"
        [ -z "$SSID" ]  && SSID=$(sq "SELECT CAST(ssid AS TEXT) $beaconq;")
        [ -z "$CHAN" ]  && CHAN=$(sq "SELECT channel $beaconq;")
        [ -z "$RSSI" ]  && RSSI=$(sq "SELECT signal FROM wifi_device WHERE hash=$APH;")
        [ -z "$FREQ" ]  && FREQ=$(sq "SELECT freq FROM wifi_device WHERE hash=$APH;")
        [ -z "$PACKETS" ] && PACKETS=$(sq "SELECT packets FROM wifi_device WHERE hash=$APH;")
        { [ -z "$FIRSTSEEN" ] || [ "$FIRSTSEEN" = 0 ]; } && FIRSTSEEN=$(sq "SELECT time FROM wifi_device WHERE hash=$APH;")
        if [ -z "$HIDDEN" ]; then
            hv=$(sq "SELECT hidden $beaconq;"); [ "$hv" = 1 ] && HIDDEN=yes || HIDDEN=no
        fi
    fi
fi

# ---------------------------------------------------------------------------
# Grader: grade + crypto, joined by BSSID (col 3). Also a descriptive fallback.
#   grades.tsv: grade score bssid essid chan akm cipher pmf wps attacks flags device last beacons
# ---------------------------------------------------------------------------
GRADED=0; GLINE=""
if [ -f "$GRADES" ]; then
    GLINE=$(awk -F'\t' -v b="$BN" '{ g=$3; gsub(/[^0-9A-Fa-f]/,"",g); if (tolower(g)==b) { print; exit } }' "$GRADES")
    if [ -n "$GLINE" ]; then
        GRADED=1; add_source grader
        [ -z "$SSID" ] && SSID=$(printf '%s' "$GLINE" | cut -f4)
        [ -z "$CHAN" ] && CHAN=$(printf '%s' "$GLINE" | cut -f5)
    fi
fi

# ---------------------------------------------------------------------------
# identity (now that env / recon.db / Grader have had their say)
# ---------------------------------------------------------------------------
kv bssid "$BN"
kv bssid_c "$BC"
kv ssid "$SSID"
kv oui "$OUI"
kv chan "$CHAN"
kv freq "$FREQ"
kv rssi "$RSSI"
kv enc "$ENC"
kv hidden "$HIDDEN"
kv clients "${CLIENTS:-0}"
kv firstseen "${FIRSTSEEN:-0}"
kv packets "$PACKETS"

if [ "$GRADED" = 1 ]; then
    kv grade   "$(printf '%s' "$GLINE" | cut -f1)"
    kv score   "$(printf '%s' "$GLINE" | cut -f2)"
    kv akm     "$(printf '%s' "$GLINE" | cut -f6)"
    kv cipher  "$(printf '%s' "$GLINE" | cut -f7)"
    kv pmf     "$(printf '%s' "$GLINE" | cut -f8)"
    kv wps     "$(printf '%s' "$GLINE" | cut -f9)"
    kv attacks "$(printf '%s' "$GLINE" | cut -f10)"
    kv flags   "$(printf '%s' "$GLINE" | cut -f11)"
    kv wpsinfo "$(printf '%s' "$GLINE" | cut -f12)"
    kv beacons "$(printf '%s' "$GLINE" | cut -f14)"
fi
kv graded "$GRADED"

# ---------------------------------------------------------------------------
# Crack Triage: is a crackable handshake already held?
#   triage.tsv:   grade score bssid essid kind hashes clients family class note last flags
#   captures.tsv: epoch bssid client essid kind file
# ---------------------------------------------------------------------------
HS=0
if [ -f "$TRIAGE" ]; then
    tline=$(awk -F'\t' -v b="$BN" '{ g=$3; gsub(/[^0-9A-Fa-f]/,"",g); if (tolower(g)==b) { print; exit } }' "$TRIAGE")
    if [ -n "$tline" ]; then
        HS=1; add_source cracktriage
        kv hs_grade  "$(printf '%s' "$tline" | cut -f1)"
        kv hs_kind   "$(printf '%s' "$tline" | cut -f5)"
        kv hs_hashes "$(printf '%s' "$tline" | cut -f6)"
    fi
fi
if [ -f "$CAPTURES" ]; then
    nc=$(awk -F'\t' -v b="$BN" '{ g=$2; gsub(/[^0-9A-Fa-f]/,"",g); if (tolower(g)==b) n++ } END { print n+0 }' "$CAPTURES")
    if [ "${nc:-0}" -gt 0 ] 2>/dev/null; then kv hs_captures "$nc"; [ "$HS" = 0 ] && add_source cracktriage; HS=1; fi
fi
kv hs "$HS"

# ---------------------------------------------------------------------------
# recon.db: handshake-confirmed clients + handshake count, now that APH is known
# ---------------------------------------------------------------------------
if [ -n "$APH" ]; then
    # An AP's BSSID maps to MANY wifi_device.hash rows - one per scan session -
    # and handshake.aphash references whichever hash was current when the
    # handshake was captured, not the single hash $APH happens to resolve to
    # (ssid ... LIMIT 1). Matching on $APH alone silently drops real
    # handshake-clients. Match the FULL set of this BSSID's wifi_device hashes.
    APHSET="SELECT wifi_device FROM ssid WHERE lower(replace(bssid,':',''))='$BN'"
    sq "SELECT DISTINCT w.mac FROM handshake h JOIN wifi_device w ON w.hash=h.stahash
        WHERE h.aphash IN ($APHSET) AND h.stahash IS NOT NULL;" | while IFS= read -r m; do
        [ -n "$m" ] && printf '%s\thandshake\n' "$(norm "$m")" >> "$CLI"
    done
    RECON_CLIENTS=$(grep -c . "$CLI" 2>/dev/null)
    RECON_HS=$(sq "SELECT count(*) FROM handshake WHERE aphash IN ($APHSET);")
    [ -n "$RECON_HS" ] && kv recon_handshakes "$RECON_HS"
fi
kv recon_ok "$RECON_OK"
kv recon_clients "${RECON_CLIENTS:-0}"

# ---------------------------------------------------------------------------
# siblings: BSSIDs that share the first 5 octets (same NIC, other SSIDs).
# Merge recon.db's ssid table (richer) with Grader's list; dedupe by BSSID.
# ---------------------------------------------------------------------------
STMP="$OUT/.sib.tmp"; : > "$STMP"
if [ -n "$APH" ]; then
    sq "SELECT DISTINCT lower(replace(bssid,':','')),
          (SELECT CAST(ssid AS TEXT) FROM ssid s2
             WHERE lower(replace(s2.bssid,':',''))=lower(replace(ssid.bssid,':','')) AND s2.type=8
             ORDER BY s2.time DESC LIMIT 1)
        FROM ssid
        WHERE substr(lower(replace(bssid,':','')),1,10)='$PFX'
          AND lower(replace(bssid,':',''))!='$BN';" 2>/dev/null \
        | awk -F'|' -v OFS='\t' 'NF{print $1, $2}' >> "$STMP"
fi
if [ -f "$GRADES" ]; then
    awk -F'\t' -v p="$PFX" -v self="$BN" '
        { g=$3; gsub(/[^0-9A-Fa-f]/,"",g); g=tolower(g)
          if (length(g)==12 && substr(g,1,10)==p && g!=self) print g "\t" $4 }
    ' "$GRADES" >> "$STMP"
fi
# dedupe by BSSID (col 1), keep the first non-empty name seen
awk -F'\t' '{ if (!($1 in seen)) { seen[$1]=1; name[$1]=$2; order[++n]=$1 }
             else if (name[$1]=="" && $2!="") name[$1]=$2 }
            END { for (i=1;i<=n;i++) print order[i] "\t" name[order[i]] }' "$STMP" > "$SIB"
rm -f "$STMP"
SIBLINGS=$(grep -c . "$SIB" 2>/dev/null)
kv siblings "$SIBLINGS"

# ---------------------------------------------------------------------------
# Lure Lab: was this SSID a bait that caught clients? (best effort scan)
# ---------------------------------------------------------------------------
LURE=0
if [ -n "$SSID" ] && [ -d "$LUREDIR" ]; then
    hit=$(grep -rhiF "	$SSID	" "$LUREDIR" 2>/dev/null | head -1)
    [ -n "$hit" ] && { LURE=1; add_source lurelab; }
fi
kv lure "$LURE"

# ---------------------------------------------------------------------------
# Pulse: presence data exists? (Pulse salts device MACs, so no BSSID join)
# ---------------------------------------------------------------------------
PRESENCE=0
if [ -d "$PULSEDIR" ] && [ -n "$(ls -A "$PULSEDIR" 2>/dev/null)" ]; then
    PRESENCE=1; add_source pulse
fi
kv presence "$PRESENCE"

kv sources "${SOURCES:-none}"
kv generated "$(date -u +%s 2>/dev/null || echo 0)"
[ -n "$RDB" ] && rm -f "$RDB"

# ---------------------------------------------------------------------------
# plain-text dossier
# ---------------------------------------------------------------------------
get() { awk -F'\t' -v k="$1" '$1==k{print $2; exit}' "$KV"; }
DISP_SSID=$SSID; [ -z "$DISP_SSID" ] && DISP_SSID="<hidden>"
{
    echo "AP DOSSIER  -  $DISP_SSID"
    echo "BSSID    $BC   ${OUI:+($OUI)}"
    echo "Channel  ${CHAN:--}   Freq ${FREQ:--}   RSSI ${RSSI:--} dBm   Packets ${PACKETS:--}"
    echo "Clients  ${CLIENTS:-0}   Encryption ${ENC:--}   Hidden ${HIDDEN:-no}"
    echo
    if [ "$GRADED" = 1 ]; then
        echo "GRADE    $(get grade)   ($(get akm) / $(get cipher), PMF $(get pmf), WPS $(get wps))"
        [ -n "$(get attacks)" ] && [ "$(get attacks)" != "-" ] && echo "DO       $(get attacks)"
        [ -n "$(get wpsinfo)" ] && [ "$(get wpsinfo)" != "-" ] && echo "WPS INFO $(get wpsinfo)"
        [ -n "$(get flags)" ] && [ "$(get flags)" != "-" ] && echo "FLAGS    $(get flags)"
    else
        echo "GRADE    (run Grader near this AP for a security grade)"
    fi
    echo
    if [ "$HS" = 1 ]; then
        echo "HANDSHAKE held: $(get hs_kind) ($(get hs_grade)), $(get hs_captures) capture(s). See Crack Triage."
    else
        echo "HANDSHAKE none held yet."
    fi
    if [ "${RECON_CLIENTS:-0}" -gt 0 ] 2>/dev/null; then
        echo
        echo "CLIENTS with a captured handshake ($RECON_CLIENTS):"
        while IFS="$(printf '\t')" read -r cm cv; do
            echo "  $(printf '%s' "$cm" | sed 's/../&:/g; s/:$//')"
        done < "$CLI"
    fi
    if [ "$SIBLINGS" -gt 0 ] 2>/dev/null; then
        echo
        echo "SIBLING RADIOS ($SIBLINGS, same NIC, other SSIDs):"
        while IFS="$(printf '\t')" read -r sb ss; do
            echo "  $(printf '%s' "$sb" | sed 's/../&:/g; s/:$//')  ${ss:-<hidden>}"
        done < "$SIB"
    fi
    echo
    echo "Sources: ${SOURCES:-none}"
    echo "Generated $(date -u '+%Y-%m-%d %H:%M:%SZ' 2>/dev/null)"
} > "$OUT/dossier.txt"

# ---------------------------------------------------------------------------
# self-contained HTML report (no JS, no server) - AP Dossier owns the report
# ---------------------------------------------------------------------------
esc() { sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'; }
E_SSID=$(printf '%s' "$DISP_SSID" | esc)
GRADE=$(get grade); case "$GRADE" in
    TOUGH) GC="#68e094";; SOLID) GC="#60d8c8";; FAIR) GC="#e6da60";;
    WEAK) GC="#ffb547";; FLIMSY) GC="#ff843c";; OPEN) GC="#ff6060";; *) GC="#70664e";; esac
HS_TXT="none held yet"; HS_CLR="#70664e"
[ "$HS" = 1 ] && { HS_TXT="$(get hs_kind) held ($(get hs_grade))"; HS_CLR="#ff6060"; }

{
cat <<HTMLHEAD
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>AP Dossier - ${E_SSID}</title>
<style>
:root{--bg:#0c0e0c;--card:#14160f;--line:#2a2a22;--dim:#8c8266;--mid:#ac9c74;--white:#f0f0ea}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--white);
font:15px/1.5 ui-monospace,"SF Mono",Menlo,Consolas,monospace;padding:24px}
.wrap{max-width:760px;margin:0 auto}
h1{font-size:22px;margin:0 0 2px}.sub{color:var(--dim);margin:0 0 18px;word-break:break-all}
.grade{display:inline-block;padding:3px 12px;border-radius:4px;font-weight:700;color:#000}
.card{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:14px 16px;margin:12px 0}
.card h2{font-size:12px;letter-spacing:.12em;text-transform:uppercase;color:var(--dim);margin:0 0 10px}
table{width:100%;border-collapse:collapse}td{padding:3px 0;vertical-align:top}
td.k{color:var(--dim);width:150px;white-space:nowrap;padding-right:16px}td.v{color:var(--white)}
.pill{display:inline-block;padding:1px 8px;border-radius:3px;font-size:13px;color:#000;font-weight:700}
.mono{color:var(--mid)}.muted{color:var(--dim)}
.foot{color:var(--dim);font-size:12px;margin-top:18px;border-top:1px solid var(--line);padding-top:10px}
a{color:var(--mid)}
</style></head><body><div class="wrap">
<h1>${E_SSID}</h1>
<p class="sub">${BC}${OUI:+ &middot; }$(printf '%s' "$OUI" | esc)</p>
<p><span class="grade" style="background:${GC}">${GRADE:-UNGRADED}</span></p>

<div class="card"><h2>Access point</h2><table>
<tr><td class="k">Channel</td><td class="v">${CHAN:--}${FREQ:+ &middot; ${FREQ} MHz}</td></tr>
<tr><td class="k">Signal</td><td class="v">${RSSI:--} dBm</td></tr>
<tr><td class="k">Encryption</td><td class="v">$(printf '%s' "${ENC:--}" | esc)</td></tr>
<tr><td class="k">Clients</td><td class="v">${CLIENTS:-0}</td></tr>
<tr><td class="k">Hidden</td><td class="v">${HIDDEN:-no}</td></tr>
<tr><td class="k">Packets</td><td class="v">${PACKETS:--}</td></tr>
</table></div>
HTMLHEAD

if [ "$GRADED" = 1 ]; then
cat <<HTMLGRADE
<div class="card"><h2>Security (Grader)</h2><table>
<tr><td class="k">AKM / cipher</td><td class="v">$(get akm | esc) / $(get cipher | esc)</td></tr>
<tr><td class="k">PMF</td><td class="v">$(get pmf | esc)</td></tr>
<tr><td class="k">WPS</td><td class="v">$(get wps | esc)</td></tr>
<tr><td class="k">What applies</td><td class="v">$(get attacks | esc)</td></tr>
<tr><td class="k">Flags</td><td class="v">$(get flags | esc)</td></tr>
$( w=$(get wpsinfo); [ -n "$w" ] && [ "$w" != "-" ] && echo "<tr><td class=\"k\">WPS device</td><td class=\"v\">$(printf '%s' "$w" | esc)</td></tr>" )
</table></div>
HTMLGRADE
else
echo '<div class="card"><h2>Security (Grader)</h2><p class="muted">No grade yet &mdash; run Grader near this AP.</p></div>'
fi

cat <<HTMLHS
<div class="card"><h2>Handshake (Crack Triage)</h2>
<p><span class="pill" style="background:${HS_CLR}">${HS_TXT}</span></p>
$( [ "$HS" = 1 ] && echo "<p class=\"muted\">$(get hs_captures) capture(s). Best hash in Crack Triage's best.22000.</p>" )
</div>
HTMLHS

if [ "${RECON_CLIENTS:-0}" -gt 0 ] 2>/dev/null; then
    echo "<div class=\"card\"><h2>Clients with a captured handshake</h2>"
    echo "<p class=\"muted\">${RECON_CLIENTS} client$([ "$RECON_CLIENTS" = 1 ] || printf s) with a captured handshake on file.</p><table>"
    while IFS="$(printf '\t')" read -r cm cv; do
        cmc=$(printf '%s' "$cm" | sed 's/../&:/g; s/:$//')
        echo "<tr><td class=\"k mono\">${cmc}</td><td class=\"v muted\">${cv}</td></tr>"
    done < "$CLI"
    echo "</table></div>"
fi

if [ "$SIBLINGS" -gt 0 ] 2>/dev/null; then
    echo '<div class="card"><h2>Sibling radios (same NIC)</h2><table>'
    while IFS="$(printf '\t')" read -r sb ss; do
        sbc=$(printf '%s' "$sb" | sed 's/../&:/g; s/:$//')
        echo "<tr><td class=\"k mono\">${sbc}</td><td class=\"v\">$(printf '%s' "${ss:-<hidden>}" | esc)</td></tr>"
    done < "$SIB"
    echo '</table></div>'
fi

cat <<HTMLFOOT
<p class="foot">Sources: $(printf '%s' "${SOURCES:-none}" | esc) &middot; generated $(date -u '+%Y-%m-%d %H:%M:%SZ' 2>/dev/null) &middot; passive recon, authorized use only.</p>
</div></body></html>
HTMLFOOT
} > "$OUT/report.html"

echo "dossier: $OUT  (sources: ${SOURCES:-none})"
