TITLE="BGP: the peering link fails, and traffic moves to the VPN"
SEGMENT="BGP, peering and VPN (lesson 1.6)"
PROVES="when the preferred path fails, BGP notices (hold timer, here 3 s), withdraws that path and installs the backup; traffic flows again over the VPN after a short outage; when the link returns, the preferred path comes back"
CANNOT="how long it takes in production: with default timers (keepalive 60 s, hold 180 s) and no BFD, detection can take minutes; the lab uses 1 s / 3 s"
do_break() { peering down; }
do_fix()   { peering up; wait_best 10.255.1.2; }
do_run() {
  say "1. Before: best path via peering"; echo "hops: $(hops_to_b)"
  say "2. Break: the peering link goes down; app1 asks region B every 0.25 s"
  local f="$LAB/captures/failover.txt"
  in_ns app1 sh -c 'for i in $(seq 1 60); do if curl -s -m 1 -o /dev/null http://10.1.1.10:8080/health; then echo "$(date +%s.%N | cut -c1-14) ok"; else echo "$(date +%s.%N | cut -c1-14) FAIL"; fi; sleep 0.25; done' > "$f" &
  local probe=$!; sleep 2; local t0; t0=$(date +%s); do_break
  wait $probe
  local fails first last; fails=$(grep -c FAIL "$f"); first=$(grep -m1 FAIL "$f" | cut -d' ' -f1); last=$(grep FAIL "$f" | tail -1 | cut -d' ' -f1)
  echo "probes: $(grep -c ok "$f") ok, $fails failed; outage $(awk -v a="$first" -v b="$last" 'BEGIN{ if (a=="") print "none"; else printf "%.1f s (first to last failed probe)", b-a+1 }')"
  docker exec pulse-rtr-a grep "ADJCHANGE: neighbor 10.255.1.2" /tmp/frr.log | tail -1 | cut -c1-120
  say "3. After: BGP's choice and the path"
  local t h; t=$(bgp_best); echo "$t" | grep -E "Paths|best|10\.255" | head -6; h=$(hops_to_b); echo "hops: $h"
  check "the outage was short (failed probes: $fails, under 24 = 6 s)" test "$fails" -lt 24
  check "BGP logged the peering session going down (ADJCHANGE ... Down)" bash -c "docker exec pulse-rtr-a grep 'ADJCHANGE: neighbor 10.255.1.2' /tmp/frr.log | tail -1 | grep -q Down"
  check "best path is now the VPN (10.255.0.2): the only path left, and best" is_best 10.255.0.2
  check "traffic now goes through the tunnel: hop 3 is 10.255.0.2" equals "$h" "10.0.2.1,10.0.1.20,10.255.0.2,10.1.1.10"
  check "after the outage, region B answers again" has '"region": "B"' "$(regionb_get)"
  say "4. Fix: the peering link is back, and the preferred path returns"
  do_fix; h=$(hops_to_b); echo "hops: $h"
  check "back on peering" equals "$h" "10.0.2.1,10.0.1.20,10.255.1.2,10.1.1.10"
}
