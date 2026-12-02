# Pulse report generator (busybox awk compatible).
#
# Vars: RUN (run dir with buckets.csv, heartbeat.csv, presence.csv),
#       TZOFF (seconds east of UTC), BUCKET (seconds, default 900),
#       SUMMARY (path for the short on-screen summary), HOURLY (CSV path)
# Or:   CLOCK=<epoch> with TZOFF prints "YYYY-MM-DD HH:MM" and exits.
#
# A bucket counts as covered when the capture daemon's per-minute heartbeat
# was present for at least two thirds of the part of it inside the run (a run
# that starts at 15:20 has 10 minutes of the 15:15 slot, not 15); at least
# 5 minutes of it must be inside the run. Covered buckets with no probes are
# real zeros, uncovered ones are gaps.

function civil(days,    z, era, doe, yoe, y, doy, mp, d, m) {
    z = days + 719468
    era = int(z / 146097)
    doe = z - era * 146097
    yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
    y = yoe + era * 400
    doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
    mp = int((5 * doy + 2) / 153)
    d = doy - int((153 * mp + 2) / 5) + 1
    m = (mp < 10) ? mp + 3 : mp - 9
    if (m <= 2) y++
    return sprintf("%04d-%02d-%02d", y, m, d)
}

function days_from_civil(y, m, d,    era, yoe, doy, doe) {
    y -= (m <= 2)
    era = int(y / 400)
    yoe = y - era * 400
    doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
    doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
    return era * 146097 + doe - 719468
}

function lday(t) { return int((t + TZOFF) / 86400) }
function lhour(t) { return int(((t + TZOFF) % 86400) / 3600) }
function lmin(t) { return int(((t + TZOFF) % 3600) / 60) }
function wday(day) { return substr("ThuFriSatSunMonTueWed", (day % 7) * 3 + 1, 3) }
function stamp(t) { return civil(lday(t)) sprintf(" %02d:%02d", lhour(t), lmin(t)) }
function hh(h) { return sprintf("%02d:00", (h + 24) % 24) }

function out(s) {
    print s
    if (SUMMARY != "") print s > SUMMARY
}

BEGIN {
    if (BUCKET == "") BUCKET = 900
    TZOFF += 0
    if (CLOCK != "") { print stamp(CLOCK + 0); exit }
    if (TOEPOCH != "") {      # local "YYYY-MM-DD HH:MM" -> UTC epoch, or nothing
        if (TOEPOCH ~ /^[0-9][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9] [0-2][0-9]:[0-5][0-9]$/) {
            split(TOEPOCH, t, /[- :]/)
            if (t[2] >= 1 && t[2] <= 12 && t[3] >= 1 && t[3] <= 31 && t[4] <= 23)
                print days_from_civil(t[1], t[2], t[3]) * 86400 + t[4] * 3600 + t[5] * 60 - TZOFF
        }
        exit
    }

    FS = ","
    need = int(BUCKET / 60 * 2 / 3)
    while ((getline line < (RUN "/heartbeat.csv")) > 0) {
        split(line, f, ",")
        b = int(f[1] / BUCKET) * BUCKET
        beats[b]++
        if (first == "" || f[1] < first) first = f[1]
        if (f[1] > last) last = f[1]
        batt_last = f[2]
    }
    # run extent from events.csv (start; stop if it stopped), else heartbeats
    while ((getline line < (RUN "/events.csv")) > 0) {
        split(line, f, ",")
        if (f[2] == "started" && (rstart == "" || f[1] < rstart)) rstart = f[1]
        if (f[2] == "stopped" && f[1] > rstop) rstop = f[1]
    }
    if (rstart == "") rstart = first - 60
    rend = (rstop > last) ? rstop : last
    for (b in beats) {
        ov = ((b + BUCKET < rend) ? b + BUCKET : rend) - ((b > rstart) ? b : rstart)
        if (ov >= 300 && beats[b] >= int(ov / 60 * 2 / 3)) cov[b] = 1
    }

    while ((getline line < (RUN "/buckets.csv")) > 0) {
        split(line, f, ",")
        b = f[1]
        if (!(b in cov)) continue
        if (f[2] + 0 > lo[b] + 0) lo[b] = f[2] + 0      # restarts may repeat a bucket
        if (f[3] + 0 > hi[b] + 0) hi[b] = f[3] + 0
        if (f[9] + 0 > pr[b] + 0) pr[b] = f[9] + 0
        if (f[11] + 0 > bt[b] + 0) bt[b] = f[11] + 0      # Bluetooth (v0.3+)
    }

    ncov = 0
    for (b in cov) {
        ncov++
        l = lo[b] + 0
        if (peak_b == "" || l > lo[peak_b] + 0) peak_b = b
        if (bt[b] + 0 > 0 && (bt_peak == "" || bt[b] + 0 > bt[bt_peak] + 0)) bt_peak = b
        k = lday(b) SUBSEP lhour(b)
        hsum_lo[k] += l
        hsum_hi[k] += hi[b] + 0
        hsum_pr[k] += pr[b] + 0
        hsum_bt[k] += bt[b] + 0
        hn[k]++
        days[lday(b)] = 1
    }

    # Global devices present in >= 90% of covered buckets = always on
    while ((getline line < (RUN "/presence.csv")) > 0) {
        split(line, f, ",")
        if (f[1] in cov) seen[f[2]]++
    }
    always = 0
    total_global = 0
    for (k in seen) {
        total_global++
        if (seen[k] >= 0.9 * ncov) always++
    }

    if (ncov == 0) {
        out("No covered time yet.")
        out("Need " need "+ min of capture per " int(BUCKET / 60) "-min slot.")
        exit
    }

    # Hourly averages (an hour needs 2+ covered buckets) and hour-of-day profile
    hmax = 0
    for (k in hn) {
        if (hn[k] < 2) continue
        split(k, p, SUBSEP)
        hlo[k] = hsum_lo[k] / hn[k]
        if (hlo[k] > hmax) hmax = hlo[k]
        prof_sum[p[2]] += hlo[k]
        prof_bt[p[2]] += hsum_bt[k] / hn[k]
        prof_n[p[2]]++
        if (HOURLY != "") hourly_rows[k] = 1
    }
    pmax = 0
    for (h = 0; h < 24; h++)
        if (prof_n[h]) {
            prof[h] = prof_sum[h] / prof_n[h]
            if (prof[h] > pmax) pmax = prof[h]
            profb[h] = prof_bt[h] / prof_n[h]
        }

    # Arrival / departure waves: biggest rise and fall between adjacent hours
    rise = 0; fall = 0
    for (h = 0; h < 24; h++) {
        g = (h + 23) % 24
        if (!prof_n[h] || !prof_n[g]) continue
        d = prof[h] - prof[g]
        if (d > rise) { rise = d; rise_h = h }
        if (d < fall) { fall = d; fall_h = h }
    }

    # Quiet window: longest circular run of hours within 20% of the range
    # above the baseline (always-on devices never leave, so not 20% of peak)
    pmin = pmax
    for (h = 0; h < 24; h++) if (prof_n[h] && prof[h] < pmin) pmin = prof[h]
    quiet = pmin + 0.2 * (pmax - pmin)
    best = 0
    for (s = 0; s < 24; s++) {
        n = 0
        while (n < 24 && prof_n[(s + n) % 24] && prof[(s + n) % 24] <= quiet) n++
        if (n > best) { best = n; best_s = s }
    }

    hours_cov = ncov * BUCKET / 3600
    out("Covered: " sprintf("%.1f", hours_cov) " h over " length_days() " day(s)")
    out("Peak: ~" lo[peak_b] + 0 "-" hi[peak_b] + 0 " devices at " stamp(peak_b))
    if (rise > 0) out("Arrivals: " hh(rise_h - 1) "-" hh(rise_h) " (+" sprintf("%.0f", rise) ")")
    if (fall < 0) out("Departures: " hh(fall_h - 1) "-" hh(fall_h) " (" sprintf("%.0f", fall) ")")
    if (best > 0 && best < 24 && pmax > pmin) out("Quietest: " hh(best_s) "-" hh(best_s + best) " (<=" sprintf("%.0f", quiet) ")")
    out("Always-on: " always " of " total_global " fixed-MAC devices")
    if (bt_peak != "") out("Bluetooth: peak " bt[bt_peak] + 0 " at " stamp(bt_peak))
    SUMMARY = ""

    print ""
    print "Window: " stamp(first) " to " stamp(last) " (UTC" sprintf("%+.1f", TZOFF / 3600) ")"
    print "Coverage: " ncov " of " int((last - first) / BUCKET) + 1 " " int(BUCKET / 60) "-min slots"
    if (batt_last != "") print "Battery at last heartbeat: " batt_last "%"
    print ""
    print "Devices per hour (low estimate), scaled 1-9 to the busiest hour (" sprintf("%.0f", hmax) ")."
    print "'.' = nobody seen, blank = not covered."
    print ""
    print "            0         1         2"
    print "            012345678901234567890123"
    for (dd = min_day(); dd <= max_day(); dd++) {
        if (!(dd in days)) continue
        row = ""
        for (h = 0; h < 24; h++) {
            k = dd SUBSEP h
            if (!(k in hlo)) c = " "
            else if (hlo[k] == 0 || hmax == 0) c = "."
            else { c = int(9 * hlo[k] / hmax + 0.999); if (c > 9) c = 9 }
            row = row c
        }
        print wday(dd) " " substr(civil(dd), 6) " |" row "|"
    }
    print ""
    print "Hour-of-day profile (avg low estimate" (bt_peak != "" ? "; BT = Bluetooth devices" : "") "):"
    for (h = 0; h < 24; h++) {
        if (!prof_n[h]) continue
        bar = ""
        n = (pmax > 0) ? int(30 * prof[h] / pmax + 0.5) : 0
        for (i = 0; i < n; i++) bar = bar "#"
        if (bt_peak != "") printf "  %s %5.1f  BT %5.1f %s\n", hh(h), prof[h], profb[h], bar
        else printf "  %s %5.1f %s\n", hh(h), prof[h], bar
    }
    print ""
    print "How to read this: 'low' counts each fixed-MAC device once plus one per"
    print "distinct randomized-MAC fingerprint (identical phones collapse into one);"
    print "'high' counts every MAC (rotating phones count more than once). The truth"
    print "is in between; the shape over time is what matters. Phones that are"
    print "connected and idle probe rarely, so absolute numbers undercount."
    if (bt_peak != "") {
        print "Bluetooth counts devices, not people (a phone, a watch and earbuds are"
        print "three), and BLE addresses rotate about every 15 minutes."
    }

    if (HOURLY != "") {
        print "date,hour,low_avg,high_avg,probes,bt_avg" > HOURLY
        for (dd = min_day(); dd <= max_day(); dd++)
            for (h = 0; h < 24; h++) {
                k = dd SUBSEP h
                if (k in hourly_rows)
                    printf "%s,%02d,%.1f,%.1f,%d,%.1f\n", civil(dd), h, hlo[k], hsum_hi[k] / hn[k], hsum_pr[k], hsum_bt[k] / hn[k] >> HOURLY
            }
    }
}

function min_day(    d, m) { m = ""; for (d in days) if (m == "" || d + 0 < m) m = d + 0; return m }
function max_day(    d, m) { m = ""; for (d in days) if (m == "" || d + 0 > m) m = d + 0; return m }
function length_days(    d, n) { n = 0; for (d in days) n++; return n }
