#!/bin/bash
# PEEPING TOM HUNTER engine — passive wireless-camera detection (Wi-Fi + Bluetooth).
#
#   peepingtomhunter.sh [recon.db] [out_dir] [cameras.tsv]
#
# Reads a read-only COPY of recon.db (PineAP may hold the live file) and, if
# enabled, a passive blue5 scan. Matches every device against cameras.tsv
# (OUI / SSID / BT-UUID / BT-name) and scores a confidence. Transmits nothing.
#
# Writes:
#   cameras_found.tsv  one row per candidate, best first:
#     kind  mac  vendor  confidence  signals  band  chan  signal  name  evidence
#   summary.kv         counts for the screen / web UI
#
# Bluetooth: set LENS_BT=1 (needs blue5 scanner running). The blue5ctl output
# FORMAT below is provisional — confirm on hardware (see README). Override the
# source for testing with BT_SRC (a command or 'cat <file>').
#
# Authorized / own-premises use only.
set -u
export PATH="${PATH:-/usr/sbin:/usr/bin:/sbin:/bin}"

RECONDB="${1:-/root/recon/recon.db}"
OUT="${2:-/root/loot/peepingtomhunter}"
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
CAMERAS="${3:-$SELF_DIR/cameras.tsv}"
LENS_BT="${LENS_BT:-0}"
BT_SRC="${BT_SRC:-timeout 6 blue5ctl fetch -n 200 -s rssi}"

mkdir -p "$OUT"
FOUND="$OUT/cameras_found.tsv"
SUMMARY="$OUT/summary.kv"
: > "$FOUND"

TMP=$(mktemp -d 2>/dev/null || echo "$OUT/.tmp.$$"); mkdir -p "$TMP"
cleanup() { rm -rf "$TMP" "$OUT/.recon.copy.db" 2>/dev/null; }
trap cleanup EXIT

if [ ! -f "$CAMERAS" ]; then
    echo "peepingtomhunter: cameras.tsv not found at $CAMERAS" >&2
    { echo "wifi	0"; echo "bt	0"; echo "total	0"; echo "strong	0"; } > "$SUMMARY"
    exit 0
fi

DEVTMP="$TMP/dev.tsv"; SSDTMP="$TMP/ssid.tsv"
: > "$DEVTMP"; : > "$SSDTMP"

# ---- Wi-Fi: read a copy of recon.db ---------------------------------------
# recon.db can hold 100k+ mostly-randomized client MACs. Pre-filter the device
# query to our camera OUIs so neither SQLite nor the matcher wades through all of
# them (an unfiltered sweep stalled for minutes on a long-running Pager).
OUILIST=$(awk -F'\t' '$1=="oui" && $2 ~ /^[0-9a-f]{6}$/{printf "%s'\''%s'\''", s, $2; s=","}' "$CAMERAS")
# SSID coarse prefilter: a SOUND superset LIKE clause (the mandatory literal core
# of each pattern). SQLite prunes 150k rows to the camera-ish few; awk still does
# the exact regex on the survivors, so correctness is unchanged. Empty => a pattern
# had no literal core, so we skip the prefilter (slower but still correct).
SSIDLIKE=$(awk -F'\t' '
  $1=="ssid"{
    core=$2; sub(/^\^/,"",core)
    while(match(core,/^(\([^)]*\)|\[[^]]*\])\??/)) core=substr(core,RLENGTH+1)
    if(match(core,/^[a-z0-9-]+/)){ core=substr(core,1,RLENGTH); gsub(/[%_'\'']/,"",core)
      if(core!=""){ printf "%s lower(ssid) LIKE '\''%%%s%%'\''", sep, core; sep=" OR"; next } }
    bad=1
  } END{ if(bad) exit 2 }' "$CAMERAS") || SSIDLIKE=""
if [ -f "$RECONDB" ] && command -v sqlite3 >/dev/null 2>&1; then
    RDB="$OUT/.recon.copy.db"
    if cp "$RECONDB" "$RDB" 2>/dev/null; then
        OUIFILT="AND 0"
        [ -n "$OUILIST" ] && OUIFILT="AND substr(lower(replace(mac,':','')),1,6) IN ($OUILIST)"
        # one row per camera-OUI device (deduped across per-scan hashes); strongest signal
        sqlite3 -separator "	" "$RDB" \
          "SELECT trim(lower(replace(mac,':',''))), max(signal), max(freq), sum(packets)
             FROM wifi_device WHERE trim(mac)!='' $OUIFILT GROUP BY 1;" 2>/dev/null > "$DEVTMP"
        # SSIDs worth matching: a camera-ish name OR any SSID of a camera-OUI device
        # (the latter keeps channel/name enrichment for OUI-detected cameras).
        SPRE=""
        [ -n "$SSIDLIKE" ] && SPRE="($SSIDLIKE)"
        [ -n "$OUILIST" ]  && SPRE="${SPRE:+$SPRE OR }substr(lower(replace(bssid,':','')),1,6) IN ($OUILIST)"
        SWHERE="trim(bssid)!=''"
        [ -n "$SPRE" ] && SWHERE="$SWHERE AND ($SPRE)"
        sqlite3 -separator "	" "$RDB" \
          "SELECT lower(replace(bssid,':','')), ssid, max(type), max(channel), max(signal), max(freq)
             FROM ssid WHERE $SWHERE GROUP BY 1, ssid;" 2>/dev/null > "$SSDTMP"
    fi
fi

# ---- match + score (busybox-awk safe) -------------------------------------
awk -F'\t' -v CAM="$CAMERAS" -v SSD="$SSDTMP" -v DEV="$DEVTMP" '
function addev(key,txt,con,ven,  w){
    w=(con=="high"?3:(con=="med"?2:1))
    evc[key]=(evc[key]==""? txt"("con")" : evc[key]";"txt"("con")")
    evn[key]++
    if(w>mw[key]){ mw[key]=w; vend[key]=ven }
}
function band(f){ if(f>=2400&&f<2500)return "2.4"; if(f>=4900&&f<5900)return "5"; if(f>=5925&&f<7125)return "6"; return "?" }
function colon(h){ if(length(h)!=12) return h;
    return substr(h,1,2)":"substr(h,3,2)":"substr(h,5,2)":"substr(h,7,2)":"substr(h,9,2)":"substr(h,11,2) }
FILENAME==CAM {
    if($1=="oui"){ oui[$2]=$3; ouic[$2]=$4 }
    else if($1=="ssid"){ sN++; sp[sN]=$2; sv[sN]=$3; sc[sN]=$4; allpat=(allpat==""?"":allpat"|")"("$2")" }
    next
}
FILENAME==SSD {
    b=$1; s=tolower($2)
    if($2!="" && ess[b]=="") ess[b]=$2
    if($4!="" && ch[b]=="") ch[b]=$4
    # signal/freq straight from the ssid table, so an SSID-only match (whose MAC
    # the OUI-filtered device query never returned) still gets a band + strength.
    if($5!="" && (!(b in smax) || $5+0>smax[b]+0)){ smax[b]=$5; sfr[b]=$6 }
    if(s!="" && allpat!="" && match(s,allpat))
        for(i=1;i<=sN;i++) if(match(s,sp[i])) addev(b,"ssid~"sp[i],sc[i],sv[i])
    next
}
FILENAME==DEV {
    m=$1; sig[m]=$2; fr[m]=$3; pk[m]=$4
    o=substr(m,1,6)
    if(o in oui) addev(m,"oui~"oui[o],ouic[o],oui[o])
    next
}
END{
    for(m in evc){
        if(mw[m]<=1 && evn[m]<2) continue    # a lone low-confidence hint: suppress
        w=mw[m]; lab=(w>=3?"STRONG":(w>=2?"MAYBE":"WEAK"))
        if(lab=="WEAK" && evn[m]>=2) lab="MAYBE"
        rank=(lab=="STRONG"?0:(lab=="MAYBE"?1:2))
        dsig=(m in sig)?sig[m]:((m in smax)?smax[m]:"")
        dfr =(m in fr) ?fr[m] :((m in sfr) ?sfr[m] :"")
        sg=(dsig==""? -99 : dsig); strg=100+sg
        printf "%d\t%d\twifi\t%s\t%s\t%s\t%d\t%s\t%s\t%s\t%s\t%s\n",
               rank, strg, colon(m), vend[m], lab, evn[m], band(dfr),
               (ch[m]==""?"?":ch[m]), (dsig==""?"?":dsig), (ess[m]==""?"":ess[m]), evc[m]
    }
}' "$CAMERAS" "$SSDTMP" "$DEVTMP" | sort -t"	" -k1,1n -k2,2nr | cut -f3- >> "$FOUND"

# ---- Bluetooth (best-effort; format provisional — see README) -------------
if [ "$LENS_BT" = "1" ]; then
    $BT_SRC 2>/dev/null | awk -F'\t' -v CAM="$CAMERAS" '
    function addev(key,txt,con,ven,  w){
        w=(con=="high"?3:(con=="med"?2:1))
        evc[key]=(evc[key]==""? txt"("con")" : evc[key]";"txt"("con")")
        evn[key]++; if(w>mw[key]){ mw[key]=w; vend[key]=ven }
    }
    FNR==NR {
        if($1=="btuuid"){ bu[$2]=$3; buc[$2]=$4 }
        else if($1=="btname"){ bN++; bp[bN]=$2; bv[bN]=$3; bc[bN]=$4 }
        next
    }
    {
        # robust parse: find a MAC token, an RSSI-looking int, rest = name.
        line=tolower($0); mac=""; rssi=""; name=""
        n=split($0,F,/[ \t]+/)
        for(i=1;i<=n;i++){
            if(F[i] ~ /^[0-9a-fA-F]{2}([:-][0-9a-fA-F]{2}){5}$/) { mac=tolower(F[i]); gsub(/[:-]/,"",mac) }
            else if(F[i] ~ /^-?[0-9]+$/ && F[i]+0<=0 && F[i]+0>=-120 && rssi=="") rssi=F[i]
            else name=(name==""?F[i]:name" "F[i])
        }
        if(mac=="") next
        lname=tolower(name)
        for(i=1;i<=bN;i++) if(lname!="" && match(lname,bp[i])) addev(mac,"btname~"bp[i],bc[i],bv[i])
        for(u in bu) if(index(line,u)) addev(mac,"btuuid~"bu[u],buc[u],bu[u])
        if(mac in evc){ rs[mac]=(rssi==""?"?":rssi); nm[mac]=name }
    }
    END{
        for(m in evc){
            if(mw[m]<=1 && evn[m]<2) continue    # a lone low-confidence hint: suppress
            w=mw[m]; lab=(w>=3?"STRONG":(w>=2?"MAYBE":"WEAK"))
            if(lab=="WEAK" && evn[m]>=2) lab="MAYBE"
            printf "bt\t%s\t%s\t%s\t%d\t%s\t%s\t%s\t%s\t%s\n",
                   m, vend[m], lab, evn[m], "BT", "-", (rs[m]==""?"?":rs[m]), nm[m], evc[m]
        }
    }' "$CAMERAS" - >> "$FOUND"
fi

# ---- summary --------------------------------------------------------------
WIFI_N=$(awk -F'\t' '$1=="wifi"{n++} END{print n+0}' "$FOUND")
BT_N=$(awk -F'\t' '$1=="bt"{n++} END{print n+0}' "$FOUND")
STRONG_N=$(awk -F'\t' '$4=="STRONG"{n++} END{print n+0}' "$FOUND")
TOTAL_N=$(awk 'END{print NR+0}' "$FOUND")
{
    echo "wifi	$WIFI_N"
    echo "bt	$BT_N"
    echo "strong	$STRONG_N"
    echo "total	$TOTAL_N"
} > "$SUMMARY"

exit 0
