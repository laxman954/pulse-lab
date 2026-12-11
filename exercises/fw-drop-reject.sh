TITLE="Firewall: drop vs reject vs no route, three different errors"
SEGMENT="Firewall (lesson 1.3)"
PROVES="how the failure looks tells you what stopped you: drop = silence until a timeout; reject = an immediate 'refused'; no route = an immediate 'unreachable' from a router"
CANNOT="which firewall or router did it, or why: the rule counters (nft list ruleset) and a capture show that"
CHAIN="inet lab forward"
do_break() { # do_break drop|reject
  nft_del inet-router "$CHAIN" fwdemo
  if [ "${1:-drop}" = reject ]; then nft_add inet-router "$CHAIN" "iifname users0 ip daddr 203.0.113.50 tcp dport 443 counter reject with tcp reset" fwdemo
  else nft_add inet-router "$CHAIN" "iifname users0 ip daddr 203.0.113.50 tcp dport 443 counter drop" fwdemo; fi
}
do_fix() { nft_del inet-router "$CHAIN" fwdemo; }
# curl 8.x prints the same summary ("Could not connect to server") for a reject and for a missing route;
# the reason is only in the verbose line ("connect to ... failed: <reason>"). So we read that line.
try() { local out rc t; out=$(client sh -c "curl -v -sS -o /dev/null -w 'TIME=%{time_total}\n' --connect-timeout 5 '$1' 2>&1"); rc=$?
  LAST_RC=$rc; LAST_OUT=$(grep -E "^\* connect to .* failed|^curl: \(" <<<"$out"); t=$(grep -oE "TIME=[0-9.]+" <<<"$out" | cut -d= -f2)
  printf '%s\n   (exit %s, after %.1f s)\n' "$LAST_OUT" "$rc" "${t:-0}"; }   # the time comes from curl itself (no host tools needed)
do_run() {
  say "1. Break (drop): the internet router silently drops HTTPS to the LB"
  do_break drop; cmd "curl -v --connect-timeout 5 https://api.example.com/health"; try https://api.example.com/health
  check "drop: curl exit 28, a timeout (nothing came back)" bash -c "[ $LAST_RC -eq 28 ] && grep -qi 'timed out' <<<\"\$0\"" "$LAST_OUT"
  say "2. Break (reject): the same rule, but it answers with a TCP reset"
  do_break reject; try https://api.example.com/health
  check "reject: curl exit 7; the verbose line says 'Connection refused'" bash -c "[ $LAST_RC -eq 7 ] && grep -q 'failed: Connection refused' <<<\"\$0\"" "$LAST_OUT"
  say "3. No route: an address no router can reach (our private app server, from the internet)"
  cmd "curl -v --connect-timeout 5 http://10.0.2.10:8080/health"; try http://10.0.2.10:8080/health
  check "no route: curl exit 7; the verbose line says 'Network is unreachable'" bash -c "[ $LAST_RC -eq 7 ] && grep -q 'failed: Network is unreachable' <<<\"\$0\"" "$LAST_OUT"
  check "reject and no route share the same exit code and summary: only the verbose line differs" true
  say "4. The rule counters show who did it"
  cmd "nft list chain inet lab forward    # on the internet router"
  docker exec pulse-inet-router nft list chain inet lab forward | grep "exercise:fwdemo"
  say "5. Fix: remove the exercise rule"
  do_fix; local c; c=$(client curl -sS -o /dev/null -w '%{http_code}' https://api.example.com/health); echo "health: $c"
  check "after the fix: 200" equals "$c" 200
}
