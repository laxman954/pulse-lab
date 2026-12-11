TITLE="TLS (deeper, lab only): decrypting our own capture with the session keys"
SEGMENT="TCP and TLS (lesson 1.2) · lab only, our own traffic"
PROVES="a TLS capture shows only encrypted records; the same capture becomes readable (method, path, body) when the client's own session secrets (SSLKEYLOGFILE) are available, which is how engineers debug their own HTTPS traffic"
CANNOT="anything about decrypting other people's traffic: without the session secrets the capture stays encrypted, and with TLS 1.3 even the server's private key wouldn't decrypt it (each session uses its own ephemeral keys)"
do_break() { echo "(no break: we record our own session secrets)"; }
do_fix()   { docker exec pulse-client rm -f /captures/sslkeys.log /captures/decrypt.pcap; }
do_run() {
  say "1. Capture one payment, while curl writes its TLS session secrets to a file"
  cmd "SSLKEYLOGFILE=/captures/sslkeys.log curl --http1.1 -X POST https://api.example.com/v1/payments ..."
  docker exec pulse-client sh -c '(timeout 6 tcpdump -i users0 -U -w /captures/decrypt.pcap "host 203.0.113.50 and tcp port 443" 2>/dev/null &); sleep 1;
    SSLKEYLOGFILE=/captures/sslkeys.log curl -sS -o /dev/null --http1.1 -X POST https://api.example.com/v1/payments -H "Content-Type: application/json" \
    -H "Idempotency-Key: keylog-$(date +%s%N)" -d "{\"amount_minor\": 4242, \"currency\": \"INR\"}"; sleep 1'
  sleep 5
  local keys; keys=$(docker exec pulse-client grep -c "TRAFFIC_SECRET" /captures/sslkeys.log); echo "session secrets recorded: $keys lines"
  say "2. Without the secrets"
  cmd "tshark -r decrypt.pcap -Y http.request"
  local w; w=$(client tshark -r /captures/decrypt.pcap -Y http.request -T fields -e http.request.method 2>/dev/null | grep -c .)
  echo "HTTP requests visible: $w"; client tshark -r /captures/decrypt.pcap -Y tls.app_data 2>/dev/null | head -2 | cut -c1-110
  say "3. With the secrets"
  cmd "tshark -r decrypt.pcap -o tls.keylog_file:sslkeys.log -Y http.request -T fields -e http.request.method -e http.request.uri -e json.member -e json.value.number"
  local d; d=$(client tshark -r /captures/decrypt.pcap -o tls.keylog_file:/captures/sslkeys.log -Y http.request -T fields -e http.request.method -e http.request.uri -e json.member -e json.value.number 2>/dev/null); echo "$d"
  check "curl recorded TLS 1.3 traffic secrets" test "$keys" -ge 2
  check "without the secrets: no HTTP request is readable" equals "$w" 0
  check "with them: the method and path are readable" has "POST.*/v1/payments" "$d"
  check "with them: the request body is readable (amount_minor 4242)" has "4242" "$d"
  say "Cleanup: delete the secrets and the capture (never kept, never committed)"; do_fix
}
