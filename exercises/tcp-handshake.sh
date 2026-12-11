TITLE="TCP and TLS: the handshake in a real capture, and the name that is not hidden"
SEGMENT="TCP and TLS (lessons 1.2, 1.7)"
PROVES="TCP's three-way handshake happens before TLS; the TLS ClientHello carries the server name (SNI) in clear, so an on-path observer sees which site you visit"
CANNOT="anything about the request itself (path, headers, body): after the handshake it is encrypted"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
do_run() {
  say "1. Capture on the user's machine while it makes one HTTPS request"
  cmd "tcpdump -i users0 -w /captures/handshake.pcap 'host 203.0.113.50 and tcp port 443'   # then: curl https://api.example.com/health"
  client sh -c '(timeout 6 tcpdump -i users0 -U -w /captures/handshake.pcap "host 203.0.113.50 and tcp port 443" 2>/dev/null &); sleep 1; curl -sS -o /dev/null --http1.1 https://api.example.com/health; sleep 1'
  sleep 5
  say "2. Read it back (the same file opens in Wireshark: captures/handshake.pcap)"
  cmd "tshark -r handshake.pcap"
  local t; t=$(client tshark -r /captures/handshake.pcap -T fields -e frame.number -e ip.src -e ip.dst -e tcp.flags.str -e _ws.col.Info 2>/dev/null | head -12)
  echo "$t"
  local sni; sni=$(client tshark -r /captures/handshake.pcap -Y tls.handshake.type==1 -T fields -e tls.handshake.extensions_server_name 2>/dev/null)
  echo "SNI in the ClientHello: $sni"
  check "frame 1 is the SYN from the client" bash -c "sed -n 1p <<<'$t' | grep -q '··········S·'"
  check "frame 2 is the SYN-ACK from the LB" bash -c "sed -n 2p <<<'$t' | grep -q '·······A··S·'"
  check "the ClientHello comes after the handshake" has "Client Hello" "$t"
  check "SNI 'api.example.com' is readable in the capture" equals "$sni" api.example.com
}
