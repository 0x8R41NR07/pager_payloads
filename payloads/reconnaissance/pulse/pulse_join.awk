# Pulse joiner (busybox awk compatible): turns tcpdump -e -tt output into
# one tab-separated line per frame so two captures can share one FIFO
# (lines under PIPE_BUF are written atomically).
#
# MODE=P  probe requests captured with -xx:
#         P <ts> <freq> <rssi> <hex of whole frame incl. radiotap>
# MODE=D  data frames to an AP ('type data and dir tods'):
#         D <ts> <freq> <rssi> <client mac> <bssid>
#         at most one line per client every RATE seconds (default 5)
# MODE=B  Bluetooth: `blue5ctl fetch` tables, each preceded by "@ <epoch>":
#         B <ts> <rssi> <addr> <type> <company id> <first service uuid>
#           <apple continuity type> <name>
#         (empty fields stay empty; addr is 12 lowercase hex digits)

function emit() {
    if (TS != "" && HEX != "") {
        printf "P\t%s\t%s\t%s\t%s\n", TS, FREQ, RSSI, HEX
        fflush()
    }
    TS = ""; HEX = ""
}

function header(    s) {
    TS = $1
    FREQ = ""
    RSSI = ""
    if (match($0, /[0-9]+ MHz/)) FREQ = substr($0, RSTART, RLENGTH - 4)
    if (match($0, /-[0-9]+dBm signal/)) RSSI = substr($0, RSTART, RLENGTH - 10)
}

BEGIN { if (RATE == "") RATE = 5 }

MODE == "B" {
    if ($1 == "@") { TS = $2; next }
    if (TS == "" || NF < 10 || $1 !~ /^[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f:]+$/) next
    addr = tolower($1); gsub(/:/, "", addr)
    if (length(addr) != 12) next
    type = $2
    rssi = ($3 ~ /^-?[0-9]+$/) ? $3 : ""
    # after the 10 fixed columns: [co 0xNNNN | cod NNNNNN] [name ...] [key=value ...]
    rest = $0
    for (i = 0; i < 10; i++) sub(/^[ \t]*[^ \t]+/, "", rest)
    sub(/^[ \t]+/, "", rest)
    co = ""
    if (match(rest, /^co 0x[0-9A-Fa-f]+/)) { co = toupper(substr(rest, RSTART + 5, RLENGTH - 5)); rest = substr(rest, RLENGTH + 1) }
    else if (match(rest, /^cod [0-9A-Fa-f]+/)) rest = substr(rest, RLENGTH + 1)
    n = split(rest, w, /[ \t]+/)
    name = ""; svc = ""; apple = ""
    for (i = 1; i <= n; i++) {
        if (w[i] == "") continue
        if (w[i] ~ /^svc=/) { if (svc == "") { svc = toupper(substr(w[i], 5)); sub(/,.*/, "", svc) } continue }
        if (w[i] ~ /^mfr=4[Cc]00/) { apple = toupper(substr(w[i], 9, 2)); continue }
        if (w[i] ~ /=/ || w[i] ~ /^\+[0-9]+$/ || w[i] ~ /^\[(LE|BR|BR\/EDR)\]$/) continue
        name = name (name == "" ? "" : " ") w[i]
    }
    gsub(/[\t"\\]/, "", name)
    printf "B\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", TS, rssi, addr, type, co, svc, apple, substr(name, 1, 40)
    fflush()
    next
}

/^[0-9]+\.[0-9]+ / {
    if (MODE == "P") {
        emit()
        header()
        next
    }
    # MODE D: client -> AP frames print "BSSID:<ap> SA:<client> DA:<dst>"
    if (!match($0, /BSSID:[0-9a-f:]+ SA:[0-9a-f:]+/)) next
    split(substr($0, RSTART, RLENGTH), a, / SA:/)
    bssid = substr(a[1], 7)
    sa = a[2]
    header()
    if (sa in LAST && TS - LAST[sa] < RATE) next
    LAST[sa] = TS
    printf "D\t%s\t%s\t%s\t%s\t%s\n", TS, FREQ, RSSI, sa, bssid
    fflush()
    next
}

MODE == "P" && /^[ \t]+0x[0-9a-f]+:/ {
    line = $0
    sub(/^[ \t]+0x[0-9a-f]+:[ \t]*/, "", line)
    sub(/  .*/, "", line)      # drop an ASCII column if -X was used
    gsub(/[ \t]/, "", line)
    HEX = HEX tolower(line)
}

END { if (MODE == "P") emit() }
