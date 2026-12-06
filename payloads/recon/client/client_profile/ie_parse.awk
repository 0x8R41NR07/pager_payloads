# ie_parse.awk - walk 802.11 tagged IEs out of a management frame.
#
# Two input modes:
#   tcpdump mode (default): fed `tcpdump -r f -nn -xx [-c1] "<filter>"` output.
#     Accumulates the "0xNNNN:  hhhh hhhh" hex rows; a non-hex line (the per-frame
#     header tcpdump prints) ends a frame. Skips the radiotap header and the
#     subtype-specific fixed fields, then walks the IE TLVs.
#   raw mode (-v raw=1): the whole input is ONE frame's hex (synthetic fixtures).
#     Every hex character on every line is accumulated; parsed once at END.
#
# Prints, one per line:   IE <id> <len> <value-hex>
#
# busybox-awk safe: no gensub, no bit ops, no reserved names as locals.
#
#   -v subtype=beacon|probe-req|assoc-req|reassoc-req   (fixed-field offset)
#   -v raw=0|1

function hex2dec(h,   n,i,c,d){ n=0; h=tolower(h)
  for(i=1;i<=length(h);i++){ c=substr(h,i,1)
    d=index("0123456789abcdef",c)-1; if(d<0) d=0; n=n*16+d } return n }

raw==1 {
  s=$0; gsub(/[^0-9a-fA-F]/,"",s); hex=hex s; next
}
# tcpdump hex row
/0x[0-9a-fA-F]+:/{
  line=$0
  sub(/^[^:]*:[ \t]+/,"",line)
  gsub(/[^0-9a-fA-F]/,"",line)
  hex=hex line
  seen=1
  next
}
# any other line ends the current frame (tcpdump mode only)
{ if(seen){ parse(); hex=""; seen=0 } }
# Several frames may be fed (e.g. a client's probe burst). A directed probe is
# sparse; a broadcast probe or an association request is capability-rich. Keep
# the RICHEST frame (most IEs) and emit only that, so the fingerprint reflects
# the fullest advertisement, not whichever frame happened to come first.
END{ if(raw==1 || seen) parse(); printf "%s", best }

function byte(i,   p){ p=i*2+1; return hex2dec(substr(hex,p,2)) }   # 0-based

function parse(   itlen,o,fixed,id,len,i,val,total,buf,cnt){
  if(hex=="") return
  itlen = byte(2) + byte(3)*256            # radiotap it_len (little-endian)
  o = itlen + 24                           # + 24-byte 802.11 mgmt header
  if(subtype=="beacon")            fixed=12 # timestamp8 + interval2 + cap2
  else if(subtype=="assoc-req")    fixed=4  # cap2 + listen2
  else if(subtype=="reassoc-req")  fixed=10 # cap2 + listen2 + current-ap6
  else                             fixed=0  # probe-req: IEs immediately
  o = o + fixed
  total = length(hex)/2
  buf=""; cnt=0
  while(o+2 <= total){
    id=byte(o); len=byte(o+1)
    if(o+2+len>total) break
    val=""
    for(i=0;i<len;i++) val = val sprintf("%02x", byte(o+2+i))
    buf = buf "IE " id " " len " " val "\n"
    cnt++
    o = o + 2 + len
  }
  if(cnt > bestn){ bestn=cnt; best=buf }   # richest frame wins
}
