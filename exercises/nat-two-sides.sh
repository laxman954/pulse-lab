TITLE="NAT: one connection, seen on both sides of the translation"
SEGMENT="NAT (lesson 1.4)"
PROVES="the NAT rewrites the private source (10.0.2.10:port) to its public address and a port from its range (203.0.113.10:40000-40999), and remembers the pair in its table"
CANNOT="which app request a NAT port belongs to, once many share the NAT: match by time and conntrack entries, or log the source port in the app"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
do_run() {
  say "1. Capture new connections to the partner on both NAT interfaces (pub0 = inside, wan0 = outside)"
  docker run -d --rm --name pulse-cap-nat --network container:pulse-nat "$TOOLS" tcpdump -n -l -i any 'host 203.0.113.200 and tcp[tcpflags] & tcp-syn != 0' >/dev/null
  sleep 1
  cmd "curl https://api.partner.example/health     # a new connection, from app1's network"
  in_ns app1 curl -sS -o /dev/null --cacert /lab-root.crt -w 'local port %{local_port} -> status %{http_code}\n' https://api.partner.example/health
  sleep 1; local cap; cap=$(docker logs pulse-cap-nat 2>&1 | grep Flags); docker stop pulse-cap-nat >/dev/null
  echo "$cap"
  say "2. The NAT's table (conntrack)"
  cmd "conntrack -L -p tcp --dport 443"
  local ct; ct=$(docker exec pulse-nat conntrack -L -p tcp --dport 443 2>/dev/null | grep "src=10.0.2.10 " | tail -2); echo "$ct"
  check "inside (pub0): the SYN comes from 10.0.2.10" has "pub0 +In +IP 10\.0\.2\.10\.[0-9]+ > 203\.0\.113\.200\.443: Flags \[S\]" "$cap"
  check "outside (wan0): the same SYN leaves from 203.0.113.10, port 40000-40999" has "wan0 +Out +IP 203\.0\.113\.10\.40[0-9]{3} > 203\.0\.113\.200\.443: Flags \[S\]" "$cap"
  check "the reply comes back to the NAT's address and is translated back (SYN-ACK on both sides)" has "pub0 +Out +IP 203\.0\.113\.200\.443 > 10\.0\.2\.10" "$cap"
  check "conntrack holds the pair: 10.0.2.10 <-> 203.0.113.10" has "src=10\.0\.2\.10 dst=203\.0\.113\.200 .* dst=203\.0\.113\.10" "$ct"
}
