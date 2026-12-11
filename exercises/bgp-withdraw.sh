TITLE="BGP: region B withdraws its route, and region A has no path at all"
SEGMENT="BGP, peering and VPN (lesson 1.6; the Facebook 2021 outage was a withdrawal at internet scale)"
PROVES="when region B stops advertising 10.1.0.0/16, router A removes it from both paths and from the kernel; traffic now fails at once with 'no route' from router A, though every link is still up"
CANNOT="why a route was withdrawn (a config change, a policy, a failed router): BGP logs and change records tell you"
vty_b() { docker exec pulse-rtr-b vtysh -c "configure terminal" -c "router bgp 64500" -c "address-family ipv4 unicast" -c "$1"; }
do_break() { vty_b "no network 10.1.0.0/16"; sleep 3; }
do_fix()   { vty_b "network 10.1.0.0/16"; for _ in $(seq 1 20); do bgp_best | grep -q best && break; sleep 1; done; }
do_run() {
  say "1. Break: router B stops advertising 10.1.0.0/16 (the links stay up)"
  cmd "router bgp 64500 / no network 10.1.0.0/16     # on router B"
  do_break
  local t k r; t=$(bgp_best 2>&1); k=$(docker exec pulse-rtr-a ip route show 10.1.0.0/16)
  echo "router A, show ip bgp 10.1.0.0/16: $(head -1 <<<"$t")"; echo "router A, kernel route: ${k:-(none)}"
  docker exec pulse-rtr-a vtysh -c "show bgp summary" | grep -E "^10\.255"
  cmd "curl -v http://10.1.1.10:8080/health     # from app1"
  r=$(in_ns app1 curl -v -sS -m 5 http://10.1.1.10:8080/health 2>&1 | grep -E "connect to .* failed|^curl:"); echo "$r"
  check "router A no longer has the prefix" has "Network not in table" "$t"
  check "and no kernel route for it" test -z "$k"
  check "both BGP sessions are still up (it's a withdrawal, not a link failure)" bash -c "[ \$(docker exec pulse-rtr-a vtysh -c 'show bgp summary' | grep -cE '^10\.255\.[01]\.2 .* [0-9]+ +[0-9]+ +[a-z]') -eq 2 ]"
  check "app1's request fails at once: no route to host / unreachable" has "No route to host|unreachable" "$r"
  say "2. Fix: router B advertises again"
  do_fix; check "region B reachable again" has '"region": "B"' "$(regionb_get)"
}
