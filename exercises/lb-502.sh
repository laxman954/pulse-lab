TITLE="Load balancer: the app server dies mid-request: 502, or 503 when the connection was reused"
SEGMENT="Load balancer (lesson 1.5; connection reuse, lesson 1.7; incidents, lesson 1.8)"
PROVES="with OUR tested setup (HAProxy 3.2, this lab's haproxy.cfg: default retries = 3, no redispatch): when a server's connection closes before any response, the LB answers 502 (log flags 'SH'). If the LB had sent the request on a reused keep-alive connection, it can't tell this from the server simply closing an idle connection, so it retries; against a dead server that ends in 503 (flags 'SC', retries counted in the log)"
CANNOT="why the server died (crash, out of memory, a deploy): the server's own logs and the platform's events tell you"
do_break() { lb_api 'set server be_app/app1 state maint' >/dev/null; lb_api 'set server be_app/app3 state maint' >/dev/null; partner_switch slow 4; }
do_fix() { partner_switch off; docker start pulse-app2 >/dev/null 2>&1
  lb_api 'set server be_app/app1 state ready' >/dev/null; lb_api 'set server be_app/app3 state ready' >/dev/null; wait_serving; }
app2_state() { lb_api 'show servers state be_app' | awk 'NR>2 && $4=="app2" {print $6}'; }
app2_back_by_health_checks() { # for a FRESH connection: no requests through the LB, only the LB's own health checks
  for _ in $(seq 1 30); do [ "$(app2_state)" != 2 ] && break; sleep 0.5; done   # the LB has seen app2 go down...
  for _ in $(seq 1 60); do [ "$(app2_state)" = 2 ] && return 0; sleep 1; done; return 1; }  # ...and come back up
app2_up() { # app2 healthy, AND really answering through the LB (app1, app3 are drained, so any answer comes from app2)
  docker compose -f "$LAB/compose.yaml" up -d --wait app2 >/dev/null 2>&1
  for _ in $(seq 1 60); do client curl -s -m 2 https://api.example.com/health 2>/dev/null | grep -q '"app2"' && return 0; sleep 1; done; return 1; }
crash_mid_request() { # prints the user's result; sets LBLOG
  local f="$LAB/captures/lb-502.out" key="ex502-$1-$(date +%s)"
  ( client curl -sS --max-time 20 -o /dev/null -X POST https://api.example.com/v1/payments -H 'Content-Type: application/json' \
      -H "Idempotency-Key: $key" -d '{"amount_minor": 4999, "currency": "INR"}' -w 'status=%{http_code} total=%{time_total}s\n' > "$f" 2>&1 ) & local pid=$!
  for _ in $(seq 1 50); do docker logs --since 20s pulse-partner 2>&1 | grep -q "idempotency_key=$key" && break; sleep 0.2; done
  echo "(partner log: request $key is in flight; killing app2 now)"
  docker kill pulse-app2 >/dev/null; wait $pid; RESULT=$(cat "$f"); echo "user: $RESULT"
  sleep 1; LBLOG=$(docker logs --since 20s pulse-lb 2>&1 | grep "POST .*/v1/payments" | tail -1); echo "LB log: $LBLOG"
}
do_run() {
  say "1. Setup: only app2 takes traffic (app1, app3 drained with the LB's runtime API); the partner answers after 4 s"
  do_break
  say "2. Case A: a fresh LB -> app2 connection (app2 has just restarted), app2 killed mid-request"
  docker restart pulse-app2 >/dev/null; app2_back_by_health_checks; sleep 1
  crash_mid_request fresh
  check "A: the user gets 502 at once" has "status=502" "$RESULT"
  check "A: LB log: 502 from app2, flags SH (server aborted while the LB waited for the response)" has "be_app/app2 .* 502 .* SH-- " "$LBLOG"
  say "3. Case B: the same crash, but the LB reuses a keep-alive connection to app2 (warmed by two requests)"
  app2_up
  client curl -s -o /dev/null https://api.example.com/health; client curl -s -o /dev/null https://api.example.com/health
  crash_mid_request reused
  check "B: the user gets 503 after the LB's retries (several seconds)" has "status=503 total=[5-9]\\." "$RESULT"
  check "B: LB log: flags SC and 3 retries (it treated the dead reused connection like a connect failure)" has "be_app/app2 .* 503 .* SC-- [0-9/]*/3 " "$LBLOG"
  say "4. Fix: app2 starts, all servers back, partner normal"
  do_fix; local p; p=$(pay_from_client); echo "$p" | tail -1
  check "after the fix: payment 201" has "status=201" "$p"
  echo "(Same crash, two different errors in our tested HAProxy setup: what the user saw depended on whether the LB's"
  echo " connection was reused. Other load balancers, versions or retry settings can behave differently: check yours.)"
}
