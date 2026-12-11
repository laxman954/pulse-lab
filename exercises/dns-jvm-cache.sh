TITLE="DNS (deeper): the JVM keeps its own DNS cache"
SEGMENT="DNS (lesson 1.1)"
PROVES="a Java application can keep using an old address after the resolver already returns the new one, because the JVM caches lookups itself (about 30 s by default when no TTL is configured)"
CANNOT="the exact cache time in other Java setups: it depends on the java.security settings and the JDK version in use"
do_break() { sed -i.bak 's/^api  IN A   203.0.113.50/api  IN A   203.0.113.51/' "$LAB/state/dns/example.com.zone" && rm -f "$LAB/state/dns/example.com.zone.bak"; docker kill -s HUP pulse-dns-auth >/dev/null; sleep 1; flush_resolver api.example.com; }
do_fix()   { sed -i.bak 's/^api  IN A   203.0.113.51/api  IN A   203.0.113.50/' "$LAB/state/dns/example.com.zone" && rm -f "$LAB/state/dns/example.com.zone.bak"; docker kill -s HUP pulse-dns-auth >/dev/null; sleep 1; flush_resolver api.example.com; }
do_run() {
  say "1. The Java client looks up api.example.com every second for 45 s; after 5 s the record changes"
  flush_resolver api.example.com
  cmd "jclient resolve api.example.com 45"
  local f="$LAB/captures/jvm-resolve.txt"
  docker exec pulse-jclient jclient resolve api.example.com 45 > "$f" &
  local jp=$!
  sleep 5; do_break
  local d; d=$(docker exec pulse-jclient sh -c 'getent hosts api.example.com' | awk '{print $1}')
  echo "(record changed at $(date -u +%H:%M:%S) UTC; the operating system's lookup now says: $d)"
  wait $jp; cat "$f"
  local first_new; first_new=$(grep -n "203.0.113.51" "$f" | head -1 | cut -d: -f1)
  local olds_after; olds_after=$(awk 'NR>7 && /203.0.113.50/' "$f" | wc -l | tr -d ' ')
  check "the operating system sees the new address right after the change" equals "$d" 203.0.113.51
  check "the JVM keeps returning the old address after the change ($olds_after more lookups)" test "$olds_after" -ge 10
  check "the JVM switches to the new address within the 45 s" test -n "$first_new"
  say "2. Fix: record back"
  do_fix
}
