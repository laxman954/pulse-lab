TITLE="What if the authoritative DNS server goes down? Predict first"
SEGMENT="What if...? (lessons 1.1, 1.8)"
PROVES="ns1 serves BOTH our public name and the partner's name, so its outage threatens both the users' lookups and our own outbound call; while both resolvers hold the answers in cache (IPv4 A and IPv6 AAAA), payments keep working; once the users' cached answer expires (here: flushed), they can't resolve the site at all"
CANNOT="how long a real outage stays hidden, or exactly how the failure looks: it depends on each resolver's TTL countdown and its retry state (here the user saw a timeout rather than a quick SERVFAIL; the clean SERVFAIL signature is in dns-servfail), and some resolvers serve stale answers on purpose (RFC 8767)"
do_break() { docker stop pulse-dns-auth >/dev/null; }
do_fix()   { docker start pulse-dns-auth >/dev/null; sleep 2
  docker exec pulse-resolver unbound-control -c /lab/dns/unbound-users.conf flush_infra all >/dev/null   # forget "ns1 is down"
  flush_resolver api.example.com; }
do_run() {
  local r; for r in users:resolver internal:resolver-internal; do   # a clean start: no memory of earlier failures
    docker exec "pulse-${r#*:}" unbound-control -c "/lab/dns/unbound-${r%%:*}.conf" flush_infra all >/dev/null; done
  flush_resolver api.example.com
  client dig +short api.example.com A >/dev/null; client dig +short api.example.com AAAA >/dev/null       # users' resolver: both answers cached
  in_ns app1 dig +short @10.0.1.53 api.partner.example A >/dev/null; in_ns app1 dig +short @10.0.1.53 api.partner.example AAAA >/dev/null   # ours too
  say "Both names live on ns1: api.example.com (users -> us) and api.partner.example (us -> partner)"
  say "PREDICT: ns1 (the authoritative server) goes down. Can users still pay? For how long?"
  say "RUN: ns1 stops"; do_break
  local d p; d=$(client dig +noall +answer api.example.com); echo "user's resolver: $d"
  p=$(pay_from_client); echo "payment: $(tail -1 <<<"$p")"
  check "the cached answer is still served (TTL counting down)" has "203\.0\.113\.50" "$d"
  check "payments still work" has "status=201" "$p"
  say "When the cached answer expires (here: flushed instead of waiting up to 300 s)"
  flush_resolver api.example.com
  d=$(client dig +tries=1 +timeout=10 api.example.com 2>&1 | grep -E "status:|timed out"); echo "user's resolver: $d"
  local rc; client curl -sS -o /dev/null -m 15 https://api.example.com/health 2>/dev/null; rc=$?; echo "curl exit: $rc"
  check "then no answer for the user (SERVFAIL or a timeout, depending on the resolver's retry state)" has "SERVFAIL|timed out" "$d"
  check "and users can't reach the site (curl exit 6)" equals "$rc" 6
  say "RECOVER"; do_fix
  local again; for _ in $(seq 1 15); do again=$(client dig +short +tries=1 +timeout=3 api.example.com); [ "$again" = 203.0.113.50 ] && break; sleep 1; done
  check "resolves again" equals "$again" 203.0.113.50
}
