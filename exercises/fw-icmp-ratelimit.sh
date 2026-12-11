TITLE="Firewall: the same blocked path gives two different errors (ICMP rate limiting)"
SEGMENT="Firewall (lesson 1.3)"
PROVES="a router reports 'network unreachable' with an ICMP message, but Linux limits how often it sends them (net.ipv4.icmp_ratelimit, 1000 ms by default), so fast repeated probes see some unreachables, then silent timeouts"
CANNOT="that a timeout always means a firewall drop: when error messages are rate-limited, a missing route can look like a drop too"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
probe_series() { # probe_series GAP_SECONDS COUNT
  in_ns client sh -c "for i in \$(seq 1 $2); do printf '%s  ' \$(date +%T.%N | cut -c1-12); nc -vz -w 1 10.0.2.10 8080 2>&1 | tail -1; sleep $1; done"; }
do_run() {
  docker exec pulse-inet-router sysctl net.ipv4.icmp_ratelimit
  say "1. Six probes to a private address, as fast as possible"
  cmd "for i in 1 2 3 4 5 6; do nc -vz -w 1 10.0.2.10 8080; done"
  local fast slow; fast=$(probe_series 0 6); echo "$fast"
  sleep 3
  say "2. Four probes, 1.5 s apart"
  slow=$(probe_series 1.5 4); echo "$slow"
  local fu ft su; fu=$(grep -c "unreachable" <<<"$fast"); ft=$(grep -c "timed out" <<<"$fast"); su=$(grep -c "unreachable" <<<"$slow")
  echo "fast: $fu unreachable, $ft timeouts · spaced: $su of 4 unreachable"
  check "fast probes: some 'unreachable' answers" test "$fu" -ge 1
  check "fast probes: then silent timeouts (the router stopped sending errors)" test "$ft" -ge 1
  check "spaced probes: every one gets 'unreachable'" equals "$su" 4
}
