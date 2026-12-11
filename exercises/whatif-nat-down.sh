TITLE="What if the NAT gateway stops? Predict first"
SEGMENT="What if...? (lessons 1.4, 1.8)"
PROVES="the NAT sits only on the outbound path: with it stopped, users still reach the LB and the apps (health checks pass), but every payment fails at the partner call; after it restarts, its table is empty, so the first call on an old pooled connection can be reset (as in nat-idle-reset) and a fresh one succeeds"
CANNOT="how a managed cloud NAT gateway fails or fails over (the lab's NAT is one container); and the exact symptom depends on cache state: if an app's 30 s JVM DNS cache has expired, even the partner lookup hangs, because the internal resolver also reaches ns1 through the NAT, and the user gets a 504 from the LB instead (seen in a real run)"
do_break() { docker stop pulse-nat >/dev/null; }
do_fix()   { docker start pulse-nat >/dev/null; sleep 2; }
do_run() {
  say "PREDICT: if the NAT stops, which of these still work? (a) the site's health page (b) a payment"
  echo "(Think: is the NAT on the inbound path, the outbound path, or both?)"
  local since; since=$(now_utc)
  for i in 1 2 3; do pay_from_client >/dev/null; done   # every app server has just looked up the partner (JVM DNS cache warm for 30 s)
  say "RUN: the NAT gateway stops"; do_break
  local h p; h=$(client curl -sS -o /dev/null -w 'status=%{http_code} total=%{time_total}s' https://api.example.com/health); echo "(a) health:  $h"
  p=$(pay_from_client 20); echo "(b) payment: $(tail -1 <<<"$p")"
  local al; al=$(for a in app1 app2 app3; do docker logs --since "$since" pulse-$a 2>&1; done | grep -m1 -oE "Http(Connect)?TimeoutException[^]]*|ConnectException[^]]*"); echo "app log: $al"
  say "OBSERVE"
  check "(a) inbound still works: health 200 (the NAT isn't on the inbound path)" has "status=200" "$h"
  check "(b) the payment fails: 500 (the partner can't be reached)" has "status=500" "$p"
  check "the app names a timeout on the partner connection" has "Timeout|ConnectException" "$al"
  echo "(Had the app's DNS cache expired, the lookup itself would hang too: the internal resolver also goes out through the NAT.)"
  say "RECOVER: the NAT starts again with an empty translation table"
  do_fix
  local r; r=$(for i in 1 2 3; do pay_from_client | tail -1 | cut -d' ' -f1; done | paste -sd' ' -); echo "next 3 payments: $r"
  check "payments recover (the last of 3 succeeds; an earlier one may hit a stale pooled connection)" has "status=201$" "$r"
}
