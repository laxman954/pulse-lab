TITLE="DNS failure 3: timeout, nobody answered"
SEGMENT="DNS (lesson 1.1)"
PROVES="the resolver itself could not be reached: no answer of any kind came back"
CANNOT="why: resolver down, a firewall dropping port 53, or a wrong resolver address in /etc/resolv.conf"
do_break() { docker stop pulse-resolver >/dev/null; }
do_fix()   { docker start pulse-resolver >/dev/null; sleep 2; }
do_run() {
  say "1. Break: the user's resolver (198.51.100.53) goes down"
  do_break
  cmd "dig +tries=1 +timeout=3 api.example.com"
  local out; out=$(client dig +tries=1 +timeout=3 api.example.com 2>&1); echo "$out" | grep -vE "^$|^; <<>>|global options"
  cmd "curl https://api.example.com/health"
  local t0 c rc; t0=$(date +%s); c=$(client curl -sS -o /dev/null https://api.example.com/health 2>&1); rc=$?; echo "$c   (after $(( $(date +%s) - t0 )) s)"
  check "dig: no status line at all, 'timed out' / 'no servers could be reached'" has "timed out|no servers could be reached" "$out"
  check "dig: there is no status: line (nobody answered)" bash -c "! grep -q 'status:' <<<'$out'"
  check "curl: exit 6 (same exit code as NXDOMAIN and SERVFAIL; only dig tells them apart)" equals "$rc" 6
  say "2. Fix: resolver back; confirm"
  do_fix
  out=$(client dig api.example.com); grep "status:" <<<"$out"
  check "after the fix: status NOERROR" has "status: NOERROR" "$out"
}
