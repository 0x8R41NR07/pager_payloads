#!/bin/bash
# Title: Lure Lab report
# lurelab_report.sh <results_dir>
#
# Turns a finished test's TSVs into a self-contained report.html: inline SVG
# charts, no JavaScript, no web server, no external fonts or assets. Pure bash
# + busybox awk so it runs on the Pager. Open it on a laptop or drop it
# straight into an engagement report. Writes <results_dir>/report.html.
set -u
dir=${1:?usage: lurelab_report.sh <results_dir>}
[ -f "$dir/results.tsv" ] || { echo "lurelab_report: no results.tsv in $dir" >&2; exit 1; }
sfile="$dir/state"
getkv() { sed -n "s/^$1=//p" "$sfile" 2>/dev/null | tail -n 1; }
list=$(getkv list); list=$(basename "${list:-?}" .txt)
mode=$(getkv mode); joinable=$(getkv joinable); status=$(getkv status)
started=$(getkv started); ended=$(getkv ended); rounds=$(getkv rounds)
[ -n "$started" ] || started=0
[ -n "$ended" ] || ended=0
when=$(date -d "@$started" '+%Y-%m-%d %H:%M' 2>/dev/null || date '+%Y-%m-%d %H:%M')
gen=$(date '+%Y-%m-%d %H:%M %Z' 2>/dev/null || date '+%Y-%m-%d %H:%M')
touch "$dir/catches.tsv" "$dir/names.txt" "$dir/probers.tsv"

{
cat <<HEAD
<!DOCTYPE html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Lure Lab &mdash; ${list} &mdash; ${when}</title>
<style>
  :root{
    --bg:#0d1117; --panel:#161b22; --panel2:#1c232c; --line:#2b333d;
    --fg:#e6edf3; --mut:#8b949e; --accent:#41d49a;
    --hot:#ff5c5c; --keep:#41d49a; --wild:#a855f7; --drop:#5b6472;
  }
  *{box-sizing:border-box}
  body{margin:0;background:var(--bg);color:var(--fg);
    font:15px/1.5 ui-sans-serif,-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif}
  .wrap{max-width:860px;margin:0 auto;padding:28px 20px 60px}
  h1{font-size:22px;margin:0 0 2px;letter-spacing:.5px}
  h1 .ll{color:var(--accent)}
  h2{font-size:13px;text-transform:uppercase;letter-spacing:1.4px;color:var(--mut);
    margin:34px 0 12px;font-weight:600}
  .sub{color:var(--mut);font-size:13px;margin-bottom:22px}
  .sub b{color:var(--fg);font-weight:600}
  .cards{display:grid;grid-template-columns:repeat(4,1fr);gap:12px}
  .card{background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:14px 16px}
  .card .n{font-size:26px;font-weight:700;font-variant-numeric:tabular-nums}
  .card .l{color:var(--mut);font-size:12px;text-transform:uppercase;letter-spacing:.8px;margin-top:2px}
  .panel{background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:10px 4px;overflow-x:auto}
  table{border-collapse:collapse;width:100%;font-size:14px}
  th,td{padding:9px 12px;text-align:left;white-space:nowrap}
  th{color:var(--mut);font-size:11px;text-transform:uppercase;letter-spacing:.8px;
    border-bottom:1px solid var(--line);font-weight:600}
  td{border-bottom:1px solid #20262e}
  tr:last-child td{border-bottom:0}
  td.num,th.num{text-align:right;font-variant-numeric:tabular-nums}
  .ssid{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;color:var(--fg)}
  .pill{display:inline-block;min-width:46px;text-align:center;padding:2px 8px;border-radius:999px;
    font-size:11px;font-weight:700;letter-spacing:.5px;color:#0d1117}
  .HOT{background:var(--hot)} .KEEP{background:var(--keep)} .WILD{background:var(--wild);color:#fff} .DROP{background:var(--drop);color:#c9d1d9}
  .empty{color:var(--mut);padding:14px 16px;font-style:italic}
  svg{display:block;max-width:100%;height:auto}
  .foot{color:var(--mut);font-size:12px;margin-top:40px;border-top:1px solid var(--line);padding-top:14px}
  .foot b{color:#c9d1d9}
</style>
</head><body><div class="wrap">
HEAD

awk -v list="$list" -v mode="$mode" -v joinable="$joinable" -v status="$status" \
    -v started="$started" -v ended="$ended" -v rounds="$rounds" -v when="$when" \
'
BEGIN{ FS="\t" }
function esc(s,  t){ t=s; gsub(/&/,"\\&amp;",t); gsub(/</,"\\&lt;",t); gsub(/>/,"\\&gt;",t); gsub(/"/,"\\&quot;",t); return t }
function trunc(s,n){ return (length(s)>n) ? substr(s,1,n-1) "\xe2\x80\xa6" : s }
function hhmm(a,  h,m){ h=int(a/3600); m=int((a%3600)/60); return h ":" sprintf("%02d",m) }
FILENAME ~ /results\.tsv$/ { if(FNR==1) next; r++; rssid[r]=$2; rair[r]=$3+0; rcl[r]=$4+0; rrate[r]=$5+0; rask[r]=$6+0; isname[$2]=1; next }
FILENAME ~ /names\.txt$/   { if(length($0)){ isname[$0]=1 } next }
FILENAME ~ /probers\.tsv$/ { next }
FILENAME ~ /catches\.tsv$/ { if(NF<3) next; cc++; ce[cc]=$1+0; ccl[cc]=$2; css[cc]=$3; ccount[cc]=($4+0); next }
END{
  # ---- headline numbers ----
  maxrate=0; best="\xe2\x80\x94"
  for(i=1;i<=r;i++){ if(rrate[i]>maxrate) maxrate=rrate[i] }
  if(r>=1 && rcl[1]>0) best=rssid[1]
  caught=0; for(k=1;k<=cc;k++){ if(ccount[k]==1){ key=css[k] SUBSEP ccl[k]; if(!(key in dseen)){ dseen[key]=1; caught++ } } }
  namesCaught=0; for(i=1;i<=r;i++) if(rcl[i]>0) namesCaught++

  modetxt = (mode=="rounds") ? ("rounds of " (rounds>0?rounds:"?")) : "all names at once"
  joint   = (joinable=="onair") ? "on-air only" : "whole pool joinable"
  st      = (status=="stopped") ? "stopped early" : "completed"

  print "<h1><span class=\"ll\">LURE LAB</span> &mdash; " esc(list) "</h1>"
  print "<div class=\"sub\">" esc(when) " &nbsp;&middot;&nbsp; <b>" esc(modetxt) "</b> &nbsp;&middot;&nbsp; " esc(joint) " &nbsp;&middot;&nbsp; " st "</div>"

  print "<div class=\"cards\">"
  printf "<div class=\"card\"><div class=\"n\">%d</div><div class=\"l\">names tested</div></div>\n", r
  printf "<div class=\"card\"><div class=\"n\">%d</div><div class=\"l\">clients caught</div></div>\n", caught
  printf "<div class=\"card\"><div class=\"n\">%d</div><div class=\"l\">names that caught</div></div>\n", namesCaught
  printf "<div class=\"card\"><div class=\"n ssid\" style=\"font-size:15px\">%s</div><div class=\"l\">best lure</div></div>\n", esc(trunc(best,18))
  print "</div>"

  # ---- bar chart: clients per hour ----
  print "<h2>Catch rate &mdash; clients per hour on air</h2>"
  if(r>0 && maxrate>0){
    rowH=26; padT=8; labW=210; barW=360; valW=70; W=labW+barW+valW; H=r*rowH+padT*2
    printf "<svg viewBox=\"0 0 %d %d\" role=\"img\" aria-label=\"catch rate bar chart\">\n", W, H
    for(i=1;i<=r;i++){
      y=padT+(i-1)*rowH
      col = (rcl[i]==0) ? "#5b6472" : ((rrate[i]>=0.5*maxrate) ? "#ff5c5c" : "#41d49a")
      bw = (maxrate>0)? (rrate[i]/maxrate)*barW : 0
      if(rrate[i]>0 && bw<2) bw=2
      printf "<text x=\"%d\" y=\"%d\" fill=\"#e6edf3\" font-size=\"13\" font-family=\"monospace\" text-anchor=\"end\">%s</text>\n", labW-10, y+rowH/2+4, esc(trunc(rssid[i],24))
      printf "<rect x=\"%d\" y=\"%d\" width=\"%.1f\" height=\"%d\" rx=\"3\" fill=\"%s\"/>\n", labW, y+4, bw, rowH-10, col
      printf "<text x=\"%d\" y=\"%d\" fill=\"#8b949e\" font-size=\"12\" font-family=\"monospace\">%.1f</text>\n", labW+bw+8, y+rowH/2+4, rrate[i]
    }
    print "</svg>"
  } else {
    print "<div class=\"panel\"><div class=\"empty\">No clients joined any test name.</div></div>"
  }

  # ---- leaderboard table ----
  print "<h2>Leaderboard</h2>"
  print "<div class=\"panel\"><table>"
  print "<tr><th>#</th><th></th><th>SSID</th><th class=\"num\">clients/h</th><th class=\"num\">clients</th><th class=\"num\">airtime</th><th class=\"num\">asked</th></tr>"
  for(i=1;i<=r;i++){
    tag = (rcl[i]==0) ? "DROP" : ((rrate[i]>=0.5*maxrate && maxrate>0) ? "HOT" : "KEEP")
    printf "<tr><td class=\"num\">%d</td><td><span class=\"pill %s\">%s</span></td><td class=\"ssid\">%s</td><td class=\"num\">%.1f</td><td class=\"num\">%d</td><td class=\"num\">%s</td><td class=\"num\">%d</td></tr>\n", \
      i, tag, tag, esc(rssid[i]), rrate[i], rcl[i], hhmm(rair[i]), rask[i]
  }
  print "</table></div>"

  # ---- wild: catches for names that were not under test ----
  for(k=1;k<=cc;k++){ s=css[k]; if(!(s in isname)){ key=s SUBSEP ccl[k]; if(!(key in wseen)){ wseen[key]=1; if(!(s in wc)){ worder[++wn]=s } wc[s]++ } } }
  if(wn>0){
    # insertion sort wild ssids by count desc
    for(a=2;a<=wn;a++){ key=worder[a]; b=a-1; while(b>=1 && wc[worder[b]]<wc[key]){ worder[b+1]=worder[b]; b-- } worder[b+1]=key }
    print "<h2>Caught outside the test &mdash; Mimic / probed names</h2>"
    print "<div class=\"panel\"><table>"
    print "<tr><th></th><th>SSID</th><th class=\"num\">clients</th></tr>"
    for(a=1;a<=wn;a++){ s=worder[a]; printf "<tr><td><span class=\"pill WILD\">WILD</span></td><td class=\"ssid\">%s</td><td class=\"num\">%d</td></tr>\n", esc(s), wc[s] }
    print "</table></div>"
  }

  # ---- timeline of counted catches ----
  print "<h2>Catches over time</h2>"
  t0=started+0; t1=ended+0
  mn=0; mx=0; have=0
  for(k=1;k<=cc;k++){ if(ccount[k]==1){ have++; if(mn==0||ce[k]<mn)mn=ce[k]; if(ce[k]>mx)mx=ce[k] } }
  if(t0<=0 && have){ t0=mn } 
  if(t1<=t0){ t1=(mx>t0)?mx:(t0+1) }
  if(have>0 && t1>t0){
    W=650; H=92; padX=12; plot=W-2*padX; base=58
    printf "<svg viewBox=\"0 0 %d %d\" role=\"img\" aria-label=\"catches over time\">\n", W, H
    printf "<line x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\" stroke=\"#2b333d\" stroke-width=\"1\"/>\n", padX, base, W-padX, base
    for(k=1;k<=cc;k++){ if(ccount[k]!=1) continue; x=padX+((ce[k]-t0)/(t1-t0))*plot; printf "<circle cx=\"%.1f\" cy=\"%d\" r=\"4\" fill=\"#41d49a\" fill-opacity=\"0.8\"/>\n", x, base }
    printf "<text x=\"%d\" y=\"%d\" fill=\"#8b949e\" font-size=\"11\" font-family=\"monospace\">start</text>\n", padX, base+18
    printf "<text x=\"%d\" y=\"%d\" fill=\"#8b949e\" font-size=\"11\" font-family=\"monospace\" text-anchor=\"end\">%s</text>\n", W-padX, base+18, (have " catch" (have==1?"":"es"))
    print "</svg>"
  } else {
    print "<div class=\"panel\"><div class=\"empty\">No counted catches to plot.</div></div>"
  }
}
' "$dir/results.tsv" "$dir/names.txt" "$dir/probers.tsv" "$dir/catches.tsv"

cat <<FOOT
<div class="foot">
Generated ${gen} by Lure Lab &middot; Hak5 WiFi Pineapple Pager (firmware 2.1.0).<br>
<b>Authorised use only</b> &mdash; your own networks, or an engagement where luring clients is in scope.
Raw data sits beside this file (<span class="ssid">results.tsv</span>, <span class="ssid">catches.tsv</span>, <span class="ssid">rounds.tsv</span>).
</div>
</div></body></html>
FOOT
} > "$dir/report.html"

echo "lurelab_report: wrote $dir/report.html"
