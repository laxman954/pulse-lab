TITLE="DNS: a changed record, and the stale answer until the TTL runs out"
SEGMENT="DNS (lesson 1.1)"
PROVES="after a change, the authoritative server has the new answer at once, but a resolver keeps serving its cached old answer until the TTL expires"
CANNOT="how many other resolvers in the world still hold the old answer: each has its own cache and clock"
zone() { echo "$LAB/state/dns/example.com.zone"; }
do_break() { sed -i.bak 's/^api  IN A   203.0.113.50/api  IN A   203.0.113.51/' "$(zone)" && rm -f "$(zone).bak"; docker kill -s HUP pulse-dns-auth >/dev/null; sleep 1; }
do_fix()   { sed -i.bak 's/^api  IN A   203.0.113.51/api  IN A   203.0.113.50/' "$(zone)" && rm -f "$(zone).bak"; docker kill -s HUP pulse-dns-auth >/dev/null; sleep 1; flush_resolver api.example.com; }
do_run() {
  say "1. The resolver caches the current answer"
  flush_resolver api.example.com
  client dig +noall +answer api.example.com
  say "2. Change: api.example.com now points to 203.0.113.51 (zone edited, ns1 reloaded)"
  do_break
  cmd "dig @203.0.113.53 api.example.com   # the authoritative server"
  local auth res; auth=$(client dig +noall +answer @203.0.113.53 api.example.com); echo "$auth"
  cmd "dig api.example.com                 # the user's resolver"
  res=$(client dig +noall +answer api.example.com); echo "$res"
  check "authoritative server: the new address at once (203.0.113.51)" has "203\.0\.113\.51" "$auth"
  check "resolver: still the old cached address (203.0.113.50)" has "203\.0\.113\.50" "$res"
  check "resolver: its TTL is still counting down (< 300)" test "$(awk '{print $2}' <<<"$res")" -lt 300
  say "3. When the cached answer expires (here: we flush it, instead of waiting up to 300 s)"
  flush_resolver api.example.com; res=$(client dig +noall +answer api.example.com); echo "$res"
  check "after expiry: the resolver fetches the new address" has "203\.0\.113\.51" "$res"
  say "4. Fix: the record goes back to 203.0.113.50"
  do_fix
  res=$(client dig +noall +answer api.example.com); echo "$res"
  check "after the fix: 203.0.113.50 again" has "203\.0\.113\.50" "$res"
}
