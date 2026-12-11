TITLE="VPN: what the internet sees vs what travels inside the tunnel, and the tunnel's smaller MTU"
SEGMENT="BGP, peering and VPN (lesson 1.6)"
PROVES="over the VPN, the internet path (wan0) carries only encrypted UDP between the two tunnel endpoints (203.0.113.20 <-> .30, port 51820), while inside the tunnel (wg0) the original TCP between 10.0.2.10 and 10.1.1.10 is visible; the tunnel's MTU (1420) is smaller than the link's (1500), so a 1400-byte don't-fragment ping fits over peering but not through the VPN"
CANNOT="that the tunnel is secure in every respect: it shows encryption and routing, not key management, peer authentication policy or the endpoints' own security"
do_break() { peering down; wait_best 10.255.0.2; }
pmtu_reset() { # forget the path MTU app1 learned (stored on its route; /proc/sys is read-only in a container, so re-add the route)
  docker exec pulse-app1 sh -c 'ip route del default && ip route add default via 10.0.2.1 dev app0'; }
cap() { docker run -d --name "$1" --network container:pulse-rtr-a "$TOOLS" timeout 5 tcpdump -n -l -i "$2" "$3" >/dev/null; }
do_fix()   { peering up; wait_best 10.255.1.2; pmtu_reset; }
do_run() {
  pmtu_reset   # forget any path MTU learned in an earlier run
  say "1. Over peering: a 1400-byte ping with don't-fragment set"
  local p1; p1=$(in_ns app1 ping -c 1 -W 2 -M do -s 1400 10.1.1.10 2>&1 | grep -E "bytes from|mtu|Frag|transmitted"); echo "$p1"
  say "2. Break: peering down, so traffic uses the VPN"
  do_break; echo "hops: $(hops_to_b)"
  say "3. One request, captured outside the tunnel (wan0) and inside it (wg0) on router A"
  cap pulse-cap-out wan0 'udp port 51820'; cap pulse-cap-in wg0 'tcp port 8080'   # 5 s each: the tunnel always carries keepalives
  sleep 1.5; regionb_get >/dev/null; docker wait pulse-cap-out pulse-cap-in >/dev/null
  local out in; out=$(docker logs pulse-cap-out 2>&1 | grep -E "IP " | head -4); in=$(docker logs pulse-cap-in 2>&1 | grep -E "IP " | head -4); docker rm -f pulse-cap-out pulse-cap-in >/dev/null 2>&1
  echo "outside (wan0):"; echo "$out" | sed 's/^/  /'; echo "inside (wg0):"; echo "$in" | sed 's/^/  /'
  cmd "wg show wg0"; docker exec pulse-rtr-a wg show wg0 | grep -E "endpoint|handshake|transfer" | sed 's/^/  /'
  say "4. The same 1400-byte don't-fragment ping, now through the tunnel"
  local p2; p2=$(in_ns app1 ping -c 1 -W 2 -M do -s 1400 10.1.1.10 2>&1 | grep -E "bytes from|mtu|Frag|transmitted"); echo "$p2"
  local p3; p3=$(in_ns app1 ping -c 1 -W 2 -M do -s 1392 10.1.1.10 2>&1 | grep -E "bytes from|transmitted"); echo "1392 bytes (1392 + 28 = 1420): $p3"
  check "outside the tunnel: only UDP between the endpoints, port 51820" has "203\.0\.113\.20\.51820 > 203\.0\.113\.30\.51820: UDP" "$out"
  check "outside: no sign of the inner addresses (10.0.2.10, 10.1.1.10)" bash -c "! grep -qE '10\.0\.2\.10|10\.1\.1\.10' <<<\"\$0\"" "$out"
  check "inside the tunnel: the original TCP from 10.0.2.10 to 10.1.1.10:8080" has "10\.0\.2\.10\.[0-9]+ > 10\.1\.1\.10\.8080" "$in"
  check "over peering a 1400-byte DF ping fits" has "1 received" "$p1"
  check "through the tunnel it doesn't: the router reports the smaller MTU (1420)" has "mtu ?= ?1420|Frag needed" "$p2"
  check "1392 bytes (exactly 1420 on the wire) fits through the tunnel" has "1 received" "$p3"
  say "5. app1 now remembers the smaller path MTU for this destination (Linux caches it, typically for 10 minutes)"
  cmd "ip route get 10.1.1.10     # in app1"
  local rg; rg=$(docker exec pulse-app1 ip route get 10.1.1.10); echo "$rg"
  check "the learned path MTU (1420) is cached in app1's routing table" has "mtu 1420" "$rg"
  say "6. Fix: peering back, cached path MTU flushed"; do_fix
}
