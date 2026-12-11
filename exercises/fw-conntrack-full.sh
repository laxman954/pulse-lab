TITLE="Firewall (deeper): the connection table is full, new connections are dropped"
SEGMENT="Firewall (lesson 1.3)"
PROVES="when a stateful device can't track more connections, connections already in its table keep working but every new one is dropped silently (a timeout); its counters show the drops"
CANNOT="the exact real-world symptom: a real full table ('nf_conntrack: table full, dropping packet') can't be produced per container here, because the table size is VM-wide; this SIMULATES it with a limit of 5 tracked connections per client on the internet router"
do_break() { # per-client connection limit (nft connlimit), kept in a dynamic set
  docker exec pulse-inet-router nft add set inet lab ctfull_set '{ type ipv4_addr; flags dynamic; }'
  nft_add inet-router "inet lab forward" "iifname users0 ip daddr 203.0.113.50 tcp dport 443 ct state new add @ctfull_set { ip saddr ct count over 5 } counter drop" ctfull; }
do_fix()   { nft_del inet-router "inet lab forward" ctfull; docker exec pulse-inet-router nft delete set inet lab ctfull_set 2>/dev/null; docker rm -f pulse-ct1 pulse-ct2 pulse-ct3 pulse-ct4 pulse-ct5 >/dev/null 2>&1; true; }
do_run() {
  say "1. Break (simulated): the internet router tracks at most 5 connections to the LB from one client"
  echo "(Limitation: a real nf_conntrack table is VM-wide and can't be shrunk per container; this rule SIMULATES a full table.)"
  do_break; docker exec pulse-inet-router nft list chain inet lab forward | grep ctfull
  say "2. Five long-lived connections fill it"
  local i; for i in 1 2 3 4 5; do docker run -d --rm --name pulse-ct$i --network container:pulse-client "$TOOLS" sh -c "sleep 60 | openssl s_client -quiet -connect 203.0.113.50:443 -servername api.example.com >/dev/null 2>&1" >/dev/null; done
  sleep 3
  local est; est=$(docker exec pulse-inet-router conntrack -L -p tcp --dport 443 2>/dev/null | grep -c "ESTABLISHED.*dst=203.0.113.50"); echo "tracked connections to the LB: $est"
  say "3. A sixth, new connection"
  local c rc; c=$(client curl -sS -o /dev/null --connect-timeout 4 https://api.example.com/health 2>&1); rc=$?; echo "$c (exit $rc)"
  local cnt; cnt=$(docker exec pulse-inet-router nft list chain inet lab forward | grep ctfull | grep -oE "packets [0-9]+"); echo "drop rule: $cnt"
  check "5 connections are tracked" equals "$est" 5
  check "the 6th new connection times out (exit 28)" equals "$rc" 28
  check "the router counted dropped packets" bash -c "[ \$(awk '{print \$2}' <<<\"\$0\") -gt 0 ]" "$cnt"
  say "4. Fix"; do_fix
  c=$(client curl -sS -o /dev/null -w '%{http_code}' https://api.example.com/health); echo "new connection: $c"
  check "after the fix: new connections work" equals "$c" 200
}
