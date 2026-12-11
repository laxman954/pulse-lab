TITLE="DNS: the resolver caches an answer and counts its TTL down"
SEGMENT="DNS (lesson 1.1)"
PROVES="the user's resolver serves a cached answer and its remaining TTL falls; the authoritative server always gives the full 300 s"
CANNOT="how long the operating system or the application caches the answer on top (see dns-jvm-cache)"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
do_run() {
  say "1. Empty the resolver's cache for this name, then ask twice, 3 s apart"
  flush_resolver api.example.com
  cmd "dig api.example.com            # asks the user's resolver 198.51.100.53"
  local a1 a2 auth; a1=$(client dig +noall +answer api.example.com); echo "$a1"
  sleep 3; a2=$(client dig +noall +answer api.example.com); echo "$a2"
  local t1 t2; t1=$(awk '{print $2}' <<<"$a1"); t2=$(awk '{print $2}' <<<"$a2")
  say "2. Ask the authoritative server directly"
  cmd "dig @203.0.113.53 api.example.com"
  auth=$(client dig +noall +answer @203.0.113.53 api.example.com); echo "$auth"
  check "first answer from the resolver has the full TTL (300)" equals "$t1" 300
  check "3 s later the resolver's TTL is lower ($t2 < $t1)" test "$t2" -lt "$t1"
  check "the authoritative server always says 300" equals "$(awk '{print $2}' <<<"$auth")" 300
}
