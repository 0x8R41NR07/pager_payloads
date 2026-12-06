#!/bin/bash
# clientprofile.sh - fingerprint one Wi-Fi client from the capabilities it
# advertises, and name it against your own labelled devices.
#
#   clientprofile.sh <client_mac> <out_dir>
#
# The capability IEs are not stored anywhere on the Pager (recon.db keeps MACs,
# signal and probed SSIDs, not tagged parameters), so Client Profile gets them
# from the client's own frames:
#
#   1. a short PASSIVE capture (monitor mode, filtered to the client's MAC) of
#      its probe-request / (re)association-request frames;
#   2. if that window is empty and the client's current BSSID is known, one
#      optional deauth NUDGE to make it reassociate, then a second listen;
#   3. walk the tagged IEs (ie_parse.awk), build a capability fingerprint,
#      and match it against labels.tsv (your own devices) + learned.tsv.
#
# Unknown stays "unknown" - a fingerprint with no label is reported with its
# evidence, never a made-up OS. Probed SSIDs are NOT used to profile the owner.
#
# Writes into <out_dir>:
#   profile.kv    key<TAB>value, one per line   (the on-device screen reads this)
#   profile.txt   the same as a plain-text card
#   report.html   one self-contained page, no JS, no server
#   evidence.tsv  ie_id<TAB>name<TAB>len<TAB>value   (the parsed IEs)
#
# Off-device test hooks (no radio, no device):
#   CP_HEX=<file>    parse this raw single-frame hex instead of capturing
#   CP_PCAP=<file>   parse this pcap instead of capturing
#   CP_SUBTYPE=...   frame subtype of the fixture (assoc-req|reassoc-req|probe-req)
#   CP_LABELS/CP_LEARNED  label tables; CP_LEARN=<label[,class[,os]]> learn mode
#   CP_NUDGE=0       never nudge;  CP_BT=0  skip the Bluetooth hint
#
# Authorized use only: your own devices, or an engagement where it is in scope.

export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"
SELFDIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
IEAWK="$SELFDIR/ie_parse.awk"

MAC_IN=${1:-${_RECON_SELECTED_CLIENT_MAC_ADDRESS:-${_RECON_SELECTED_CLIENT_MAC:-}}}
OUT=${2:-/root/loot/clientprofile}
if [ -z "$MAC_IN" ]; then
    echo "clientprofile.sh: no client MAC (pass one, or run from a client's recon context menu)" >&2
    exit 2
fi

norm() { printf '%s' "$1" | tr 'A-F' 'a-f' | tr -cd '0-9a-f'; }
MN=$(norm "$MAC_IN")
MC=$(printf '%s' "$MN" | sed 's/../&:/g; s/:$//')
OUI_HINT=${_RECON_SELECTED_CLIENT_OUI:-}
BSSID=$(norm "${_RECON_SELECTED_CLIENT_BSSID:-}")
FREQ=${_RECON_SELECTED_CLIENT_FREQ:-${_RECON_SELECTED_CLIENT_FREQUENCY:-}}
RSSI=${_RECON_SELECTED_CLIENT_RSSI:-}

IFACE=${CP_IFACE:-wlan1mon}
SECS=${CP_SECS:-12}
NUDGE=${CP_NUDGE:-1}
BT=${CP_BT:-1}
LOCK=${CP_LOCK:-1}
LABELS=${CP_LABELS:-$SELFDIR/labels.tsv}
LEARNED=${CP_LEARNED:-/root/loot/clientprofile/learned.tsv}
RECONDB=${CP_RECONDB:-/root/recon/recon.db}

mkdir -p "$OUT"
KV="$OUT/profile.kv"; : > "$KV"
EV="$OUT/evidence.tsv"; : > "$EV"
CAP="$OUT/cap.pcap"
kv() { printf '%s\t%s\n' "$1" "$2" >> "$KV"; }

# ---------------------------------------------------------------------------
# freq -> channel (for tuning the monitor interface)
# ---------------------------------------------------------------------------
freq2chan() {
    local f=$1
    [ -z "$f" ] && { echo ""; return; }
    if [ "$f" -ge 2412 ] && [ "$f" -le 2472 ]; then echo $(( (f-2412)/5 + 1 ))
    elif [ "$f" = 2484 ]; then echo 14
    elif [ "$f" -ge 5160 ] && [ "$f" -le 5885 ]; then echo $(( (f-5000)/5 ))
    elif [ "$f" -ge 5955 ] && [ "$f" -le 7115 ]; then echo $(( (f-5950)/5 ))   # 6 GHz
    else echo ""; fi
}

# ---------------------------------------------------------------------------
# one targeted deauth "nudge" so an idle, associated client reassociates and
# emits an association request (the richest capability frame). Best-effort:
# tries the injectors that ship on the Pager; a no-op (returns 1) if none.
# Verified against the device before shipping; authorized use only.
# ---------------------------------------------------------------------------
nudge_client() {
    local mac=$1 bss=$2 ch=$3
    [ -z "$bss" ] && return 1
    local bc; bc=$(printf '%s' "$bss" | sed 's/../&:/g; s/:$//')
    # firmware-native PineAP deauth (no injector needed):
    #   PINEAPPLE_DEAUTH_CLIENT [bssid] [target] [channel]
    if command -v PINEAPPLE_DEAUTH_CLIENT >/dev/null 2>&1; then
        PINEAPPLE_DEAUTH_CLIENT "$bc" "$mac" "${ch:-}" >/dev/null 2>&1
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# Lock the Recon radio to one channel for the capture. wlan1mon is otherwise
# swept across every band by Recon's hopper, so a plain `iw set channel` is
# instantly overridden and the dwell never lands on the client's channel - the
# reason a naive capture returns nothing. PINEAPPLE_EXAMINE_CHANNEL pins it
# (keeps Recon alive), and we always restore hopping on the way out.
# ---------------------------------------------------------------------------
LOCKED=0
unlock_recon() {
    [ "$LOCKED" = 1 ] || return 0
    PINEAPPLE_EXAMINE_RESET >/dev/null 2>&1
    PINEAPPLE_HOPPING_START >/dev/null 2>&1
    LOCKED=0
}
lock_recon() { # <channel>
    [ "$LOCK" = 1 ] && [ -n "$1" ] || return 1
    command -v PINEAPPLE_EXAMINE_CHANNEL >/dev/null 2>&1 || return 1
    PINEAPPLE_EXAMINE_CHANNEL "$1" >/dev/null 2>&1 || return 1
    LOCKED=1; return 0
}
trap 'unlock_recon' EXIT
trap 'unlock_recon; exit 130' INT TERM

# ---------------------------------------------------------------------------
# If the recon context didn't hand us the client's AP (common: the field is
# blank, or the client was probing with a random MAC and wasn't associated),
# recover the BSSID from recon.db - the AP it last completed a handshake with.
# Best-effort; empty if there's nothing on record. Needed only for the nudge.
# ---------------------------------------------------------------------------
resolve_bssid_from_db() {
    [ -f "$RECONDB" ] && command -v sqlite3 >/dev/null 2>&1 || return 1
    local db="$OUT/.recon.copy.db" b
    cp "$RECONDB" "$db" 2>/dev/null || return 1
    b=$(sqlite3 "$db" "SELECT lower(trim(ap.mac)) FROM handshake h
        JOIN wifi_device sta ON sta.hash=h.stahash
        JOIN wifi_device ap  ON ap.hash=h.aphash
        WHERE lower(trim(sta.mac))='$MN' AND ap.mac IS NOT NULL
        ORDER BY h.time DESC LIMIT 1;" 2>/dev/null)
    rm -f "$db"
    b=$(printf '%s' "$b" | tr -cd '0-9a-f')
    [ -n "$b" ] && { printf '%s' "$b"; return 0; }
    return 1
}

# ---------------------------------------------------------------------------
# acquire frames -> $CAP (live), or set FIXED_HEX for an off-device fixture
# ---------------------------------------------------------------------------
METHOD="passive"; NUDGED=0; FIXED_HEX=""; SUBTYPE=""
if [ -n "${CP_HEX:-}" ]; then
    FIXED_HEX="$CP_HEX"; SUBTYPE=${CP_SUBTYPE:-assoc-req}; METHOD="fixture"
elif [ -n "${CP_PCAP:-}" ]; then
    cp "$CP_PCAP" "$CAP" 2>/dev/null; METHOD="fixture"
else
    CH=$(freq2chan "$FREQ")
    # Pin the capture to the client's channel (see lock_recon). Fall back to a
    # plain set-channel if locking isn't available, so it still runs anywhere.
    if lock_recon "$CH"; then METHOD="passive(locked)"
    elif [ -n "$CH" ]; then iw dev "$IFACE" set channel "$CH" >/dev/null 2>&1; fi
    FILT="(type mgt subtype probe-req or subtype assoc-req or subtype reassoc-req) and ether src $MC"
    timeout "$SECS" tcpdump -i "$IFACE" -nn -s 0 -w "$CAP" "$FILT" >/dev/null 2>&1
    # Nothing yet? Resolve the AP if we must, then deauth-nudge so the client
    # reassociates and emits a full association request, and listen again.
    if [ "$(tcpdump -r "$CAP" -nn 2>/dev/null | grep -c .)" = 0 ] && [ "$NUDGE" = 1 ]; then
        [ -z "$BSSID" ] && BSSID=$(resolve_bssid_from_db || true)
        if nudge_client "$MC" "$BSSID" "$CH"; then
            NUDGED=1; METHOD="nudge"
            timeout "$SECS" tcpdump -i "$IFACE" -nn -s 0 -w "$CAP" "$FILT" >/dev/null 2>&1
        fi
    fi
    unlock_recon
fi

# ---------------------------------------------------------------------------
# pick the richest captured frame and walk its IEs -> $EV, IE_LINES
# ---------------------------------------------------------------------------
ie_from_hex() { awk -v raw=1 -v subtype="$SUBTYPE" -f "$IEAWK" "$1"; }
ie_from_pcap() { # <subtype> : feed ALL frames; ie_parse.awk keeps the richest
    tcpdump -r "$CAP" -nn -xx "type mgt subtype $1" 2>/dev/null \
        | awk -v raw=0 -v subtype="$1" -f "$IEAWK"
}
IE_LINES=""
if [ -n "$FIXED_HEX" ] && [ -f "$FIXED_HEX" ]; then
    IE_LINES=$(ie_from_hex "$FIXED_HEX")
elif [ -f "$CAP" ]; then
    for s in assoc-req reassoc-req probe-req; do
        if [ "$(tcpdump -r "$CAP" -nn -c 1 "type mgt subtype $s" 2>/dev/null | grep -c .)" -gt 0 ]; then
            SUBTYPE=$s; IE_LINES=$(ie_from_pcap "$s"); break
        fi
    done
fi

CAPTURED=0
[ -n "$IE_LINES" ] && CAPTURED=1

# ---------------------------------------------------------------------------
# IE lines -> capability features + a stable fingerprint signature
# ---------------------------------------------------------------------------
# name map for the evidence table / report
ie_name() { case "$1" in
    0) echo "SSID";; 1) echo "Supported Rates";; 3) echo "DS Channel";;
    45) echo "HT Capabilities";; 48) echo "RSN";; 50) echo "Ext Rates";;
    127) echo "Extended Caps";; 191) echo "VHT Capabilities";;
    221) echo "Vendor Specific";; 255) echo "Element Ext (HE)";; *) echo "IE $1";;
esac; }

FEAT=$(printf '%s\n' "$IE_LINES" | awk '
    $1=="IE"{
        id=$2; val=$4
        ids[id]=1
        if(id==1)  rates=rates val
        if(id==50) rates=rates val
        if(id==45) ht=substr(val,1,4)
        if(id==191) vht=substr(val,1,4)
        if(id==127) ext=val
        if(id==48) rsn=1
        if(id==255 && substr(val,1,2)=="23") he=1
        if(id==221){ oui=substr(val,1,6); if(!(oui in vseen)){vseen[oui]=1; vn++; vlist[vn]=oui} }
    }
    END{
        n=0; for(k in ids) kk[n++]=k
        # simple insertion sort of ids (small n)
        for(i=0;i<n;i++) for(j=i+1;j<n;j++) if(kk[j]+0<kk[i]+0){t=kk[i];kk[i]=kk[j];kk[j]=t}
        idl=""; for(i=0;i<n;i++) idl=idl (i?",":"") kk[i]
        # sort vendor OUIs
        for(i=1;i<=vn;i++) for(j=i+1;j<=vn;j++) if(vlist[j]<vlist[i]){t=vlist[i];vlist[i]=vlist[j];vlist[j]=t}
        vl=""; for(i=1;i<=vn;i++) vl=vl (i>1?",":"") vlist[i]
        printf "ids\t%s\n", idl
        printf "ht\t%s\n",  (ht==""?"-":ht)
        printf "vht\t%s\n", (vht==""?"-":vht)
        printf "he\t%s\n",  (he?"1":"0")
        printf "ext\t%s\n", (ext==""?"-":ext)
        printf "rsn\t%s\n", (rsn?"1":"0")
        printf "rates\t%s\n", (rates==""?"-":rates)
        printf "vendors\t%s\n", (vl==""?"-":vl)
        printf "sig\ti=%s;ht=%s;vht=%s;he=%s;x=%s;r=%s;v=%s\n", idl,(ht==""?"-":ht),(vht==""?"-":vht),(he?"1":"0"),(ext==""?"-":ext),(rates==""?"-":rates),(vl==""?"-":vl)
    }')
f() { printf '%s\n' "$FEAT" | awk -F'\t' -v k="$1" '$1==k{print $2; exit}'; }
IDS=$(f ids); HT=$(f ht); VHT=$(f vht); HE=$(f he); EXT=$(f ext); RSN=$(f rsn)
RATES=$(f rates); VENDORS=$(f vendors); SIG=$(f sig)
# short display id for the signature. Pure awk (djb2-style, + and * only, no
# bitwise) because the Pager's busybox has no cksum and busybox awk has no XOR.
# busybox awk does signed-32-bit integer math (saturates at INT_MAX), so the
# running value is kept well under 2^31 by a modulus each step (M*33 < 2^31);
# host gawk computes the identical id.
SIGID=""
[ -n "$SIG" ] && SIGID=$(printf '%s' "$SIG" | awk '
    BEGIN{ M=16777213; for(i=0;i<256;i++) ord[sprintf("%c",i)]=i }
    { s = s $0 }
    END{ h=5381; n=length(s)
         for(i=1;i<=n;i++) h=(h*33 + ord[substr(s,i,1)]) % M
         printf "%08x", h }')

# ---------------------------------------------------------------------------
# PHY generation + vendor names (best-effort, honest)
# ---------------------------------------------------------------------------
oui_name() { case "$1" in
    0017f2) echo "Apple";; 0050f2) echo "Microsoft";; 00037f) echo "Atheros";;
    506f9a) echo "Wi-Fi Alliance";; 001018|000c43|00904c) echo "Broadcom";;
    8cfdf0|000af5) echo "Qualcomm";; 004096) echo "Cisco";; *) echo "$1";;
esac; }
PHY="legacy (a/b/g)"
[ -n "$HT" ] && [ "$HT" != "-" ] && PHY="Wi-Fi 4 (n)"
[ -n "$VHT" ] && [ "$VHT" != "-" ] && PHY="Wi-Fi 5 (ac)"
[ "$HE" = 1 ] && PHY="Wi-Fi 6 (ax)"
VNAMES=""
if [ -n "$VENDORS" ] && [ "$VENDORS" != "-" ]; then
    oldIFS=$IFS; IFS=','; for o in $VENDORS; do VNAMES="$VNAMES${VNAMES:+, }$(oui_name "$o")"; done; IFS=$oldIFS
fi
APPLE=0; case ",$VENDORS," in *,0017f2,*) APPLE=1;; esac

# ---------------------------------------------------------------------------
# label match: your own devices first (exact signature), then a conservative
# heuristic. Unknown stays unknown.
#   labels.tsv / learned.tsv:  sig<TAB>label<TAB>class<TAB>os
# ---------------------------------------------------------------------------
LABEL="unknown"; CLASS="unknown"; OS="unknown"; CONF="unknown"
lookup() { [ -f "$1" ] && awk -F'\t' -v s="$SIG" '$1==s{print $2"\t"$3"\t"$4; exit}' "$1"; }
HIT=""
[ -n "$SIG" ] && HIT=$(lookup "$LEARNED"); [ -z "$HIT" ] && [ -n "$SIG" ] && HIT=$(lookup "$LABELS")
if [ -n "$HIT" ]; then
    LABEL=$(printf '%s' "$HIT" | cut -f1)
    CLASS=$(printf '%s' "$HIT" | cut -f2)
    OS=$(printf '%s' "$HIT" | cut -f3)
    CONF="exact"
elif [ "$CAPTURED" = 1 ]; then
    CONF="heuristic"
    if [ "$APPLE" = 1 ]; then CLASS="Apple device"; OS="Apple (iOS/macOS)"; fi
fi

# ---------------------------------------------------------------------------
# optional Bluetooth hint (blue5, firmware 2.0+). Best-effort, never fatal.
# ---------------------------------------------------------------------------
BT_HINT=""
if [ "$BT" = 1 ] && [ -z "${CP_HEX:-}${CP_PCAP:-}" ] && command -v blue5ctl >/dev/null 2>&1; then
    # read already-scanned devices (needs the blue5 scanner running; never fatal)
    bt=$(timeout 6 blue5ctl fetch -n 8 -s rssi 2>/dev/null | grep -iE "apple|continuity" | head -1)
    [ -n "$bt" ] && BT_HINT="nearby BT: $(printf '%s' "$bt" | sed 's/[[:space:]][[:space:]]*/ /g' | cut -c1-48)"
fi

# ---------------------------------------------------------------------------
# learn mode: label the captured signature as one of your own devices
# ---------------------------------------------------------------------------
if [ -n "${CP_LEARN:-}" ] && [ -n "$SIG" ]; then
    l=${CP_LEARN%%,*}; rest=${CP_LEARN#*,}
    c="own device"; o="unknown"
    [ "$rest" != "$CP_LEARN" ] && { c=${rest%%,*}; o2=${rest#*,}; [ "$o2" != "$rest" ] && o=$o2; }
    mkdir -p "$(dirname "$LEARNED")"
    printf '%s\t%s\t%s\t%s\n' "$SIG" "$l" "$c" "$o" >> "$LEARNED"
    LABEL=$l; CLASS=$c; OS=$o; CONF="learned"
fi

# ---------------------------------------------------------------------------
# evidence table (the IEs we based this on)
# ---------------------------------------------------------------------------
if [ "$CAPTURED" = 1 ]; then
    printf '%s\n' "$IE_LINES" | awk '$1=="IE"{print $2"\t"$3"\t"$4}' | while IFS="$(printf '\t')" read -r id len val; do
        printf '%s\t%s\t%s\t%s\n' "$id" "$(ie_name "$id")" "$len" "$val" >> "$EV"
    done
fi

# ---------------------------------------------------------------------------
# key/value for the screen
# ---------------------------------------------------------------------------
kv mac "$MN";        kv mac_c "$MC";    kv oui "$OUI_HINT"
kv bssid "$BSSID";   kv freq "$FREQ";   kv rssi "$RSSI"
kv captured "$CAPTURED"; kv method "$METHOD"; kv nudged "$NUDGED"; kv subtype "${SUBTYPE:-}"
kv phy "$PHY";       kv ht "$HT";       kv vht "$VHT";  kv he "$HE";  kv rsn "$RSN"
kv vendors "${VNAMES:-none}"; kv vendor_ouis "${VENDORS:--}"
kv sig "${SIG:--}";  kv sigid "${SIGID:--}"
kv label "$LABEL";   kv class "$CLASS"; kv os "$OS";    kv confidence "$CONF"
kv bt_hint "${BT_HINT:-}"
kv ies "$(printf '%s\n' "$IE_LINES" | grep -c '^IE ')"
kv generated "$(date -u +%s 2>/dev/null || echo 0)"

# ---------------------------------------------------------------------------
# plain-text card
# ---------------------------------------------------------------------------
{
    echo "CLIENT PROFILE  -  $MC   ${OUI_HINT:+($OUI_HINT)}"
    if [ "$CAPTURED" = 1 ]; then
        echo "Identity   ${LABEL}   [${CONF}]"
        echo "Class/OS   ${CLASS} / ${OS}"
        echo "PHY        ${PHY}   (HT ${HT}, VHT ${VHT}, HE ${HE}, RSN ${RSN})"
        echo "Vendors    ${VNAMES:-none}"
        echo "Signature  ${SIGID}"
        [ -n "$BT_HINT" ] && echo "BT hint    ${BT_HINT}"
        echo "Captured   ${SUBTYPE} via ${METHOD}${NUDGED:+ (nudged=$NUDGED)}"
        echo
        echo "Evidence (tagged IEs):"
        awk -F'\t' '{printf "  %-4s %-16s %s\n", $1, $2, (length($4)>40?substr($4,1,40)"...":$4)}' "$EV"
    else
        echo "No probe/association frames captured in ${SECS}s - the device was idle."
        echo "Retry when it is active (unlocking a phone, (re)joining a network)."
    fi
    echo
    echo "Passive capability fingerprint. Probed SSIDs are not profiled. Authorized use only."
    echo "Generated $(date -u '+%Y-%m-%d %H:%M:%SZ' 2>/dev/null)"
} > "$OUT/profile.txt"

# ---------------------------------------------------------------------------
# self-contained HTML report (no JS, no server)
# ---------------------------------------------------------------------------
esc() { sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'; }
case "$CONF" in
    exact|learned) CC="#68e094";; heuristic) CC="#e6da60";; *) CC="#70664e";; esac
E_LABEL=$(printf '%s' "$LABEL" | esc)
{
cat <<HTMLHEAD
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Client Profile - ${MC}</title>
<style>
:root{--bg:#0c0e0c;--card:#14160f;--line:#2a2a22;--dim:#8c8266;--mid:#ac9c74;--white:#f0f0ea}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--white);
font:15px/1.5 ui-monospace,"SF Mono",Menlo,Consolas,monospace;padding:24px}
.wrap{max-width:760px;margin:0 auto}
h1{font-size:22px;margin:0 0 2px}.sub{color:var(--dim);margin:0 0 18px;word-break:break-all}
.tag{display:inline-block;padding:3px 12px;border-radius:4px;font-weight:700;color:#000}
.card{background:var(--card);border:1px solid var(--line);border-radius:8px;padding:14px 16px;margin:12px 0}
.card h2{font-size:12px;letter-spacing:.12em;text-transform:uppercase;color:var(--dim);margin:0 0 10px}
table{width:100%;border-collapse:collapse}td{padding:3px 0;vertical-align:top}
td.k{color:var(--dim);width:150px;white-space:nowrap}td.v{color:var(--white)}
.mono{color:var(--mid);word-break:break-all}.muted{color:var(--dim)}
.foot{color:var(--dim);font-size:12px;margin-top:18px;border-top:1px solid var(--line);padding-top:10px}
</style></head><body><div class="wrap">
<h1>${E_LABEL}</h1>
<p class="sub">${MC}${OUI_HINT:+ &middot; }$(printf '%s' "$OUI_HINT" | esc)</p>
<p><span class="tag" style="background:${CC}">${CONF}</span></p>
HTMLHEAD

if [ "$CAPTURED" = 1 ]; then
cat <<HTMLBODY
<div class="card"><h2>Identity</h2><table>
<tr><td class="k">Device class</td><td class="v">$(printf '%s' "$CLASS" | esc)</td></tr>
<tr><td class="k">OS guess</td><td class="v">$(printf '%s' "$OS" | esc)</td></tr>
<tr><td class="k">Confidence</td><td class="v">${CONF}</td></tr>
$( [ -n "$BT_HINT" ] && echo "<tr><td class=\"k\">Bluetooth hint</td><td class=\"v\">$(printf '%s' "$BT_HINT" | esc)</td></tr>" )
</table></div>
<div class="card"><h2>Radio capabilities</h2><table>
<tr><td class="k">PHY</td><td class="v">$(printf '%s' "$PHY" | esc)</td></tr>
<tr><td class="k">HT / VHT / HE</td><td class="v">${HT} / ${VHT} / ${HE}</td></tr>
<tr><td class="k">RSN (WPA2/3)</td><td class="v">${RSN}</td></tr>
<tr><td class="k">Vendor IEs</td><td class="v">$(printf '%s' "${VNAMES:-none}" | esc)</td></tr>
<tr><td class="k">Signature</td><td class="v mono">${SIGID}</td></tr>
<tr><td class="k">Captured</td><td class="v">${SUBTYPE} via ${METHOD}</td></tr>
</table></div>
<div class="card"><h2>Evidence (tagged IEs)</h2><table>
HTMLBODY
    awk -F'\t' '{printf "<tr><td class=\"k\">%s</td><td class=\"v mono\">%s</td></tr>\n", $2, $4}' "$EV"
    echo "</table></div>"
else
    echo '<div class="card"><p class="muted">No probe/association frames captured &mdash; the device was idle. Retry when it is active.</p></div>'
fi

cat <<HTMLFOOT
<p class="foot">Passive capability fingerprint &middot; probed SSIDs not profiled &middot; generated $(date -u '+%Y-%m-%d %H:%M:%SZ' 2>/dev/null) &middot; authorized use only.</p>
</div></body></html>
HTMLFOOT
} > "$OUT/report.html"

echo "profile: $OUT  (captured=$CAPTURED label=$LABEL conf=$CONF)"
