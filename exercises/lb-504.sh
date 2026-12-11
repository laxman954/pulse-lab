TITLE="Load balancer: 504 Gateway Timeout, and the payment that went through anyway"
SEGMENT="Load balancer (lesson 1.5; timeouts, lesson 1.7; incident 3 in lesson 1.8)"
PROVES="the app waited longer than the LB was willing to (LB 'timeout server' 10 s < the app's 30 s partner timeout): the LB gave up with 504 while the app carried on and completed the payment"
CANNOT="whether the work behind a 504 succeeded or failed: check the system of record (here the database) before retrying"
do_break() { partner_switch slow 15; PARTNER_TIMEOUT_MS=30000 recreate_apps; }
do_fix()   { partner_switch off; recreate_apps; }
do_run() {
  say "1. Break: the partner takes 15 s; the app's partner timeout is raised to 30 s (the LB still waits only 10 s)"
  do_break
  say "2. A payment"
  local key="ex504-$(date +%s)"
  cmd "curl -X POST https://api.example.com/v1/payments -H 'Idempotency-Key: $key' ..."
  local p; p=$(client curl -sS --max-time 40 -X POST https://api.example.com/v1/payments -H 'Content-Type: application/json' -H "Idempotency-Key: $key" -d '{"amount_minor": 4999, "currency": "INR"}' -w '\nstatus=%{http_code} total=%{time_total}s\n' 2>&1); echo "$p"
  sleep 1; local log; log=$(docker logs --since 20s pulse-lb 2>&1 | grep "POST .*/v1/payments" | tail -1); echo "LB log: $log"
  say "3. Meanwhile the app is still waiting for the partner. 6 s later, look at the database"
  sleep 6
  local row; row=$(docker exec pulse-db psql -U postgres -d payments -tAc "SELECT status, partner_ref IS NOT NULL FROM payments WHERE idempotency_key='$key'"); echo "payment $key in the database: $row"
  check "the user gets 504 after about 10 s" has "status=504 total=10\\." "$p"
  check "the LB log shows 504 with termination flags sH (server timeout)" has " 504 .* sH-- " "$log"
  check "the payment was approved anyway (APPROVED, with a partner reference)" equals "$row" "APPROVED|t"
  say "4. Fix: partner fast again, app timeout back to 5 s"
  do_fix; p=$(pay_from_client); echo "$p" | tail -1
  check "after the fix: payment 201" has "status=201" "$p"
}
