TITLE="TLS: what an on-path observer reads over plain HTTP, and how a redirect and HSTS fix it"
SEGMENT="TCP and TLS (lesson 1.2) · lab only, our own traffic"
PROVES="over plain HTTP anyone on the path reads the whole request, password included; over HTTPS they see only encrypted records; a redirect still leaks the first request; HSTS makes the client switch to HTTPS before sending anything"
CANNOT="that a first-ever visit is protected: HSTS only works once the browser has seen the header (or the site is on the browsers' preload list)"
HTTPCFG="$LAB/state/lb/fe_http.cfg"
open_port80() { nft_add inet-router "inet lab forward" "iifname users0 ip daddr 203.0.113.50 tcp dport 80 accept" http80
                nft_add lb "inet edge input" "iifname wan0 tcp dport 80 accept" http80; }
do_break() { # a legacy plain-HTTP login page on port 80
  printf 'frontend fe_http_lab\n    bind 203.0.113.50:80\n    http-request return status 200 content-type text/plain string "logged in (lab demo)" if { path /login }\n' > "$HTTPCFG"
  open_port80; docker kill -s USR2 pulse-lb >/dev/null; sleep 2; }
use_redirect() {
  printf 'frontend fe_http_lab\n    bind 203.0.113.50:80\n    http-request redirect scheme https code 301\n' > "$HTTPCFG"
  docker kill -s USR2 pulse-lb >/dev/null; sleep 2; }
do_fix() { rm -f "$HTTPCFG"; nft_del inet-router "inet lab forward" http80; nft_del lb "inet edge input" http80; docker kill -s USR2 pulse-lb >/dev/null; sleep 2; }
watch_start() { docker run -d --rm --name pulse-sniff --network container:pulse-inet-router "$TOOLS" tcpdump -n -l -A -i wan0 "host 203.0.113.50 and tcp port $1" >/dev/null; sleep 1; }
watch_stop()  { sleep 1; SNIFF=$(docker logs pulse-sniff 2>&1); docker stop pulse-sniff >/dev/null; }
LOGIN='user=demo&password=lab-only-secret'
do_run() {
  say "1. Break: a plain-HTTP login page on port 80. An observer on the path (the internet router) watches"
  do_break; watch_start 80
  cmd "curl -d '$LOGIN' http://api.example.com/login"
  client curl -sS -d "$LOGIN" http://api.example.com/login; echo
  watch_stop; echo "observer sees:"; grep -E "POST /login|password=" <<<"$SNIFF" | sed 's/^.*\(POST \/login\)/\1/; s/^.*\(user=demo\)/\1/' | head -3
  check "over HTTP the observer reads the password" has "password=lab-only-secret" "$SNIFF"
  say "2. The same login over HTTPS"
  watch_start 443
  client curl -sS -o /dev/null -d "$LOGIN" https://api.example.com/login
  watch_stop; echo "observer sees: $(grep -c 'length' <<<"$SNIFF") packets, encrypted; the password appears $(grep -c 'lab-only-secret' <<<"$SNIFF") times"
  check "over HTTPS the password does not appear" bash -c "! grep -q 'lab-only-secret' <<<\"\$0\"" "$SNIFF"
  say "3. First fix: port 80 only redirects to HTTPS. But the first request was already sent in clear"
  use_redirect; watch_start 80
  client curl -sS -o /dev/null -w 'HTTP %{http_code} -> %{redirect_url}\n' -d "$LOGIN" http://api.example.com/login
  watch_stop
  check "the redirect works (301 to https)" bash -c "docker exec pulse-client curl -s -o /dev/null -w '%{http_code}' http://api.example.com/login | grep -q 301"
  check "but the password still crossed the network once, in clear" has "password=lab-only-secret" "$SNIFF"
  say "4. Full fix: HSTS. After one HTTPS visit the client remembers 'HTTPS only' and never sends HTTP again"
  cmd "curl --hsts /tmp/hsts.txt https://api.example.com/health     # LB sends: strict-transport-security: max-age=31536000"
  client curl -sS -o /dev/null -D - --hsts /tmp/hsts.txt https://api.example.com/health | grep -i strict-transport
  watch_start 80
  cmd "curl -v --hsts /tmp/hsts.txt -d '...' http://api.example.com/login"
  local v; v=$(client curl -v -sS -o /dev/null --hsts /tmp/hsts.txt -d "$LOGIN" http://api.example.com/login 2>&1 | grep -iE "hsts|^> POST|Connected to")
  echo "$v"; watch_stop
  check "curl switched to HTTPS by itself because of HSTS" has "HSTS" "$v"
  check "nothing at all was sent to port 80" bash -c "! grep -q 'lab-only-secret' <<<\"\$0\"" "$SNIFF"
  say "5. Fix: port 80 closed again (the lab's normal state: HTTPS only)"
  do_fix
  local rc; client curl -sS -o /dev/null --connect-timeout 3 http://api.example.com/ 2>/dev/null; rc=$?
  check "port 80 is closed again (timeout)" equals "$rc" 28
}
