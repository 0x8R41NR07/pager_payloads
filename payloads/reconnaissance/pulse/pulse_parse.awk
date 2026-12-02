# Pulse stream parser (busybox awk compatible).
#
# Input: tab-separated lines from pulse_join.awk
#   P <ts> <freq> <rssi> <hex>          probe request (whole frame, radiotap first)
#   D <ts> <freq> <rssi> <mac> <bssid>  data frame from a client to its AP
#   B <ts> <rssi> <addr> <type> <co> <svc> <apple> <name>   Bluetooth (blue5)
#
# Outputs
#   stdout    per finished bucket:
#             bucket,low,high,global,rand_macs,fp24,fp5,fp6,probes,connected,bt,bt_public
#   PRESENCE  bucket,hash                  salted hash per fixed MAC (always-on)
#   DEVICES   key\tmac\tkind\tvendor\tname\tfirst   on first sight or new name
#   HIST      window,key,max_rssi,frames   per HIST_RES window
#   FINE      same per FINE_RES window, one file per hour: FINE/<hour epoch>.csv
#             (short time-machine views; the browser reloads only the current hour)
#   LIVE      JSON snapshot of the last LIVE_CELLS x LIVE_RES seconds,
#             rewritten every LIVE_EVERY seconds (tmp file + mv)
#
# Vars: SALT BUCKET PRESENCE DEVICES HIST HIST_RES FINE FINE_RES LIVE LIVE_RES LIVE_CELLS
#       LIVE_EVERY OUI (vendor file) IDENT (1 = keep MACs and names)
#       BTCO BTUUID (blue5's company / service UUID lists, "XXXX<tab>Name")
#
# Counting model, per bucket (probe requests only, as before):
#   low  = fixed MACs + max over bands of distinct randomized-MAC fingerprints
#   high = fixed MACs + distinct randomized MACs
#   connected = distinct clients seen sending data (shown, not in low/high)
#   bt = distinct Bluetooth addresses, bt_public = those with a fixed address
#        (BLE random addresses rotate about every 15 min, so bt overcounts
#        like high does; one person often carries several BT devices)
#
# Device kinds: fixed (global MAC), random (randomized-MAC probe fingerprint
# cluster, one per band), conn (randomized MAC seen sending data: phones use
# one stable MAC per network, so it holds still while connected), bt
# (Bluetooth address seen by blue5).

function hb(i) {    # byte i (0-based) of the current frame
    return HEXV[substr(HEX, i * 2 + 1, 1)] * 16 + HEXV[substr(HEX, i * 2 + 2, 1)]
}

function le32(i) {
    return hb(i) + hb(i + 1) * 256 + hb(i + 2) * 65536 + hb(i + 3) * 16777216
}

function hash(s,    h, i) {
    h = SALT
    for (i = 1; i <= length(s); i++)
        h = (h * 33 + ORD[substr(s, i, 1)] + 1) % 4294967296
    return sprintf("%04x%04x", int(h / 65536), h % 65536)
}

function is_random(mac) { return int(HEXV[substr(mac, 2, 1)] / 2) % 2 == 1 }

function pretty(mac) {
    return substr(mac, 1, 2) ":" substr(mac, 3, 2) ":" substr(mac, 5, 2) ":" \
           substr(mac, 7, 2) ":" substr(mac, 9, 2) ":" substr(mac, 11, 2)
}

function ascii(start, n,    s, i, c) {     # bytes -> printable text
    s = ""
    for (i = 0; i < n; i++) {
        c = hb(start + i)
        s = s ((c in CHR) ? CHR[c] : "")
    }
    return clean(s)
}

function clean(s) {
    gsub(/["\\\t]/, "", s)
    gsub(/^ +| +$/, "", s)
    return substr(s, 1, 40)
}

function vendor(mac,    o, cmd, line) {
    o = toupper(substr(mac, 1, 2) ":" substr(mac, 3, 2) ":" substr(mac, 5, 2))
    if (o in VCACHE) return VCACHE[o]
    line = ""
    if (OUI != "") {
        cmd = "grep -i -m1 '^" o "' '" OUI "' 2>/dev/null"
        cmd | getline line
        close(cmd)
    }
    sub(/^[0-9A-Fa-f:.-]+[ \t]+/, "", line)
    VCACHE[o] = clean(line)
    return VCACHE[o]
}

function lookup(file, id,    cmd, line) {   # "XXXX<tab>Name" lists
    if (file == "" || id == "") return ""
    if ((file, id) in LCACHE) return LCACHE[file, id]
    line = ""
    cmd = "grep -i -m1 '^" id "[[:space:]]' '" file "' 2>/dev/null"
    cmd | getline line
    close(cmd)
    sub(/^[0-9A-Fa-f]+[ \t]+/, "", line)
    sub(/,? (Inc\.?|LLC|Ltd\.?|Co\., Ltd\.?|Corporation|Corp\.?|GmbH|AB|AG|A\/S)$/, "", line)
    LCACHE[file, id] = clean(line)
    return LCACHE[file, id]
}

# Apple Continuity message type (first byte after 4C00) -> what the device is doing
function apple_kind(t) {
    if (t == "05") return "AirDrop"
    if (t == "07") return "AirPods"
    if (t == "09") return "AirPlay"
    if (t == "0C") return "Handoff"
    if (t == "0F") return "Nearby Action"
    if (t == "10") return "Nearby"
    if (t == "12") return "Find My"
    return ""
}

# Vendor-specific IEs that betray the maker of a randomized-MAC phone
function ie_vendor(oui) {
    if (oui == "0017f2") return "Apple"
    if (oui == "0000f0") return "Samsung"
    if (oui == "8cfdf0") return "Qualcomm"
    if (oui == "001018" || oui == "00904c") return "Broadcom"
    return ""
}

function meta(key) {
    if (DEVICES == "") return
    printf "%s\t%s\t%s\t%s\t%s\t%d\n", key, DMAC[key], DKIND[key], DVEN[key], DNAME[key], DFIRST[key] >> DEVICES
    fflush(DEVICES)
}

function touch(key, mac, kind, ven, rssi, ts,    w, c) {
    w = int(ts / HIST_RES) * HIST_RES
    if (HWIN == "" || w > HWIN) { flush_hist(); HWIN = w }
    if (!(key in DFIRST)) {
        DFIRST[key] = int(ts)
        DKIND[key] = kind
        DVEN[key] = ven
        DNAME[key] = ""
        DMAC[key] = IDENT ? pretty(mac) : ""
        NEWMETA[key] = 1
    }
    if (IDENT && kind == "random") DLMAC[key] = pretty(mac)    # rotates
    DLAST[key] = ts
    if (rssi != "") DRSSI[key] = rssi

    HF[key]++
    if (rssi != "" && (!(key in HR) || rssi + 0 > HR[key] + 0)) HR[key] = rssi
    if (FINE != "") {
        w = int(ts / FINE_RES) * FINE_RES
        if (FWIN == "" || w > FWIN) { flush_fine(); FWIN = w }
        FF[key]++
        if (rssi != "" && (!(key in FR) || rssi + 0 > FR[key] + 0)) FR[key] = rssi
    }

    c = int(ts / LIVE_RES)
    if (rssi != "" && (!((key, c) in L) || rssi + 0 > L[key, c] + 0)) L[key, c] = rssi
    else if (!((key, c) in L)) L[key, c] = ""
}

function set_name(key, name) {
    if (!IDENT || name == "" || DNAME[key] == name) return
    DNAME[key] = name
    NEWMETA[key] = 1
}

function flush_meta(    k) {
    for (k in NEWMETA) { meta(k); delete NEWMETA[k] }
}

function flush_hist(    k) {
    flush_meta()
    if (HWIN == "") return
    for (k in HF) {
        if (HIST != "") printf "%d,%s,%s,%d\n", HWIN, k, HR[k], HF[k] >> HIST
        delete HF[k]
        delete HR[k]
    }
    if (HIST != "") fflush(HIST)
}

function flush_fine(    k, f) {
    if (FWIN == "") return
    f = FINE "/" int(FWIN / 3600) * 3600 ".csv"
    if (f != FFILE) { if (FFILE != "") close(FFILE); FFILE = f }   # one open file at a time
    for (k in FF) {
        printf "%d,%s,%s,%d\n", FWIN, k, FR[k], FF[k] >> f
        delete FF[k]
        delete FR[k]
    }
    fflush(f)
}

function counts(    k) {
    N_G = N_R = N24 = N5 = N6 = N_C = N_B = N_BP = 0
    for (k in BTA) N_B++
    for (k in BTP) N_BP++
    for (k in G) N_G++
    for (k in R) N_R++
    for (k in C) N_C++
    for (k in F) {
        if (substr(k, 1, 1) == "2") N24++
        else if (substr(k, 1, 1) == "5") N5++
        else N6++
    }
    N_LO = N24
    if (N5 > N_LO) N_LO = N5
    if (N6 > N_LO) N_LO = N6
    N_LO += N_G
    N_HI = N_G + N_R
}

function flush_bucket(    k) {
    if (CUR == "") return
    counts()
    printf "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n", CUR, N_LO, N_HI, N_G, N_R, N24, N5, N6, PROBES, N_C, N_B, N_BP
    fflush()
    for (k in G) printf "%d,%s\n", CUR, G[k] >> PRESENCE
    fflush(PRESENCE)
    for (k in G) delete G[k]
    for (k in R) delete R[k]
    for (k in F) delete F[k]
    for (k in C) delete C[k]
    for (k in BTA) delete BTA[k]
    for (k in BTP) delete BTP[k]
    PROBES = 0
}

function bucket(ts,    b) {
    b = int(ts / BUCKET) * BUCKET
    # The probe and data captures interleave slightly out of order; a late
    # frame counts into the open slot instead of reopening a closed one.
    if (CUR == "" || b > CUR) { flush_bucket(); CUR = b }
}

function write_live(now,    tmp, c0, k, c, sep, sep2, x, p) {
    if (LIVE == "") return
    flush_meta()
    tmp = LIVE ".tmp"
    counts()
    c0 = int(now / LIVE_RES) - LIVE_CELLS + 1
    printf "{\"now\":%d,\"res\":%d,\"cells\":%d,\"ident\":%d,", now, LIVE_RES, LIVE_CELLS, IDENT > tmp
    printf "\"slot\":{\"start\":%d,\"low\":%d,\"high\":%d,\"probes\":%d,\"conn\":%d,\"bt\":%d},", CUR, N_LO, N_HI, PROBES, N_C, N_B > tmp
    printf "\"devices\":[" > tmp
    sep = ""
    for (k in DLAST) {
        if (DLAST[k] < c0 * LIVE_RES) continue
        printf "%s{\"k\":\"%s\",\"m\":\"%s\",\"t\":\"%s\",\"v\":\"%s\",\"n\":\"%s\",\"f\":%d,\"l\":%d,\"r\":%s,\"c\":[", \
            sep, k, (k in DLMAC) ? DLMAC[k] : DMAC[k], DKIND[k], DVEN[k], DNAME[k], DFIRST[k], DLAST[k], \
            ((DRSSI[k] == "") ? "null" : DRSSI[k]) > tmp
        sep2 = ""
        for (c = c0; c < c0 + LIVE_CELLS; c++) {
            if (!((k, c) in L)) continue
            printf "%s[%d,%s]", sep2, c - c0, ((L[k, c] == "") ? "null" : L[k, c]) > tmp
            sep2 = ","
        }
        printf "]}" > tmp
        sep = ","
    }
    printf "]}\n" > tmp
    close(tmp)
    system("mv -f '" tmp "' '" LIVE "'")
    for (x in L) {               # drop cells that scrolled out
        split(x, p, SUBSEP)
        if (p[2] < c0) delete L[x]
    }
    NEXT_LIVE = now + LIVE_EVERY
}

function probe(ts, band, rssi,    rt, present, off, flags, fcs, end, p, tag, len, fp, mac, sub_ext, oui, ven, name, q, e, t, l, dname, model, manuf, key) {
    rt = hb(2) + hb(3) * 256
    if (rt < 8 || length(HEX) / 2 < rt + 24) return
    if (hb(rt) != 64) return            # management frame, probe request

    # Radiotap Flags tell whether an FCS trails the frame
    fcs = 0
    present = le32(4)
    off = 8
    p = present
    while (p >= 2147483648) { p = le32(off); off += 4 }   # extended present words
    if (present % 4 >= 2) {
        if (present % 2 == 1) {          # TSFT: 8 bytes, 8-aligned
            if (off % 8) off += 8 - off % 8
            off += 8
        }
        flags = hb(off)
        if (int(flags / 16) % 2 == 1) fcs = 4
    }

    mac = substr(HEX, (rt + 10) * 2 + 1, 12)
    end = length(HEX) / 2 - fcs

    # Fingerprint: element IDs in order plus the values that are stable per
    # device model (rates, capabilities, vendor OUIs); never SSID or channel.
    fp = ""; ven = ""; dname = ""; model = ""; manuf = ""
    p = rt + 24
    while (p + 2 <= end) {
        tag = hb(p)
        len = hb(p + 1)
        if (p + 2 + len > end) break
        fp = fp tag ":"
        if (tag == 1 || tag == 50 || tag == 45 || tag == 127 || tag == 191)
            fp = fp substr(HEX, (p + 2) * 2 + 1, len * 2)
        else if (tag == 221 && len >= 4) {
            oui = substr(HEX, (p + 2) * 2 + 1, 6)
            fp = fp substr(HEX, (p + 2) * 2 + 1, 8)
            if (ven == "") ven = ie_vendor(oui)
            if (oui == "0050f2" && hb(p + 5) == 4) {     # WPS: TLV attributes
                q = p + 6; e = p + 2 + len
                while (q + 4 <= e) {
                    t = hb(q) * 256 + hb(q + 1)
                    l = hb(q + 2) * 256 + hb(q + 3)
                    if (q + 4 + l > e) break
                    if (t == 4113) dname = ascii(q + 4, l)        # 0x1011 Device Name
                    else if (t == 4131) model = ascii(q + 4, l)   # 0x1023 Model Name
                    else if (t == 4129) manuf = ascii(q + 4, l)   # 0x1021 Manufacturer
                    q += 4 + l
                }
            }
        } else if (tag == 255 && len >= 1) {
            sub_ext = hb(p + 2)
            fp = fp sub_ext
            if (sub_ext == 35) fp = fp "=" substr(HEX, (p + 3) * 2 + 1, (len - 1) * 2)
        }
        fp = fp ";"
        p += 2 + len
    }
    name = dname
    if (name == "" && model != "") name = (manuf != "" && index(model, manuf) == 0) ? manuf " " model : model

    bucket(ts)
    PROBES++
    if (is_random(mac)) {
        R[mac] = 1
        F[band "|" fp] = 1
        key = "f" hash(band "|" fp)
        touch(key, mac, "random", ven, rssi, ts)
        BAND_OF[key] = band
    } else {
        if (!(mac in G)) G[mac] = hash(mac)
        key = "m" (IDENT ? mac : G[mac])
        touch(key, mac, "fixed", vendor(mac), rssi, ts)
    }
    set_name(key, name)
}

function data(ts, rssi, mac,    key) {
    mac = tolower(mac)
    gsub(/:/, "", mac)
    if (length(mac) != 12) return
    bucket(ts)
    C[mac] = 1
    key = "m" (IDENT ? mac : hash(mac))
    if (is_random(mac)) touch(key, mac, "conn", "", rssi, ts)
    else touch(key, mac, "fixed", vendor(mac), rssi, ts)
}

function bt(ts, rssi, addr, type, co, svc, apple, name,    key, ven, a) {
    if (length(addr) != 12) return
    bucket(ts)
    BTA[addr] = 1
    if (type !~ /-R$/) BTP[addr] = 1          # LE-P, BR/EDR, DUAL: fixed address
    key = "b" (IDENT ? addr : hash(addr))
    if (!(key in DFIRST)) {
        ven = lookup(BTCO, co)
        if (ven == "") ven = lookup(BTUUID, svc)
        if (ven == "" && type !~ /-R$/) ven = vendor(addr)
        a = apple_kind(apple)
        if (a != "") ven = (ven == "" ? "Apple" : ven) " " a
    }
    touch(key, addr, "bt", ven, rssi, ts)
    set_name(key, clean(name))
}

BEGIN {
    FS = "\t"
    if (BUCKET == "") BUCKET = 900
    if (HIST_RES == "") HIST_RES = 300
    if (FINE_RES == "") FINE_RES = 60
    if (LIVE_RES == "") LIVE_RES = 10
    if (LIVE_CELLS == "") LIVE_CELLS = 60
    if (LIVE_EVERY == "") LIVE_EVERY = 3
    if (PRESENCE == "") PRESENCE = "/dev/null"
    if (IDENT == "") IDENT = 1
    IDENT += 0
    split("0 1 2 3 4 5 6 7 8 9 a b c d e f", h, " ")
    for (i = 1; i <= 16; i++) HEXV[h[i]] = i - 1
    for (i = 32; i < 127; i++) { CHR[i] = sprintf("%c", i); ORD[CHR[i]] = i }
    CUR = ""; HWIN = ""; FWIN = ""; FFILE = ""; PROBES = 0; NEXT_LIVE = 0
}

$1 == "P" && NF >= 5 {
    HEX = $5
    band = "2"
    if ($3 + 0 >= 5925) band = "6"
    else if ($3 + 0 >= 4900) band = "5"
    probe($2, band, $4)
    if ($2 >= NEXT_LIVE) write_live(int($2))
    next
}

$1 == "B" && NF >= 9 {
    bt($2, $3, $4, $5, $6, $7, $8, $9)
    if ($2 >= NEXT_LIVE) write_live(int($2))
    next
}

$1 == "D" && NF >= 6 {
    data($2, $4, $5)
    if ($2 >= NEXT_LIVE) write_live(int($2))
    next
}

END {
    flush_bucket()
    flush_hist()
    flush_fine()
    last = 0
    for (k in DLAST) if (DLAST[k] > last) last = DLAST[k]
    if (last) write_live(int(last))
}
