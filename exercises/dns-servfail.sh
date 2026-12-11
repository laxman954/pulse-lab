TITLE="DNS failure 2: SERVFAIL, the resolver could not get an answer"
SEGMENT="DNS (lesson 1.1)"
PROVES="the resolver is up and answered, but it could not reach the authoritative server (or got a broken answer)"
CANNOT="which of those it was: the resolver's own log, or asking the authoritative server directly, tells you"
do_break() { docker stop pulse-dns-auth >/dev/null; flush_resolver api.example.com; }
do_fix()   { docker start pulse-dns-auth >/dev/null; sleep 2; flush_resolver api.example.com; }
do_run() {
  say "1. Break: the authoritative server (ns1, 203.0.113.53) goes down; the resolver's cache is empty"
  do_break
  cmd "dig +tries=1 +timeout=20 api.example.com"
  local t0 out; t0=$(date +%s); out=$(client dig +tries=1 +timeout=20 api.example.com); grep -E "status:|Query time|^;; SERVER" <<<"$out"
  echo "(answered after $(( $(date +%s) - t0 )) s: the resolver tried, gave up, and said so)"
  cmd "dig @203.0.113.53 api.example.com     # ask the authoritative server yourself"
  local direct; direct=$(client dig +tries=1 +timeout=3 @203.0.113.53 api.example.com 2>&1 | grep -E "timed out|no servers|status:"); echo "$direct"
  local rc; client curl -sS -o /dev/null --max-time 30 https://api.example.com/health 2>/dev/null; rc=$?
  check "dig: status SERVFAIL (the resolver answered)" has "status: SERVFAIL" "$out"
  check "asking ns1 directly: no answer at all" has "timed out|no servers" "$direct"
  check "curl: exit 6, could not resolve host" equals "$rc" 6
  say "2. Fix: ns1 back; confirm"
  do_fix
  out=$(client dig api.example.com); grep "status:" <<<"$out"
  check "after the fix: status NOERROR" has "status: NOERROR" "$out"
}
