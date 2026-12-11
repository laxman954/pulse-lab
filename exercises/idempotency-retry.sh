TITLE="Idempotency: retrying a payment safely, without charging twice"
SEGMENT="Connections: retries (lesson 1.7; the 504 from lb-504; lesson 1.8)"
PROVES="a retry after a 504 is only safe if it reuses the same Idempotency-Key: with a new key the payment is recorded and charged twice; with the same key the server answers 409 while the first attempt is still running and then replays the original result: one row, one partner charge. Two identical requests at the same moment are charged once"
CANNOT="that the partner would not double-charge on its own: our app passes the key on, but whether the partner honours it is the partner's contract (our mock does not deduplicate)"
psql_n() { docker exec pulse-db psql -U postgres -d payments -tAc "$1"; }
charges() { docker logs pulse-partner 2>&1 | grep -c "200 partner_ref=.* idempotency_key=$1 "; }
post() { # post KEY [max-time] -> body + status line
  client curl -sS --max-time "${2:-40}" -X POST https://api.example.com/v1/payments -H 'Content-Type: application/json' \
    -H "Idempotency-Key: $1" -d '{"amount_minor": 4999, "currency": "INR"}' -w '\nstatus=%{http_code} total=%{time_total}s\n' 2>&1; }
do_break() { partner_switch slow 15; PARTNER_TIMEOUT_MS=30000 recreate_apps; }   # same setup as lb-504
do_fix()   { partner_switch off; recreate_apps; }
do_run() {
  say "Setup (as in lb-504): the partner takes 15 s, the app waits up to 30 s, the LB only 10 s"
  do_break
  local ts; ts=$(date +%s)
  say "1. A naive client: it gets 504, and retries with a NEW key (same user, same amount)"
  local k1="naive-a-$ts" k2="naive-b-$ts" r1 r2
  r1=$(post "$k1"); echo "first try  ($k1): $(tail -1 <<<"$r1")"
  r2=$(post "$k2"); echo "retry      ($k2): $(tail -1 <<<"$r2")"
  sleep 8   # both partner calls finish in the background
  local rows_naive c1 c2; rows_naive=$(psql_n "SELECT count(*) FROM payments WHERE idempotency_key IN ('$k1','$k2') AND status='APPROVED'")
  c1=$(charges "$k1"); c2=$(charges "$k2")
  echo "database: $rows_naive approved payments · partner charges: $c1 + $c2"
  check "naive retry: both attempts gave 504" bash -c "grep -q 'status=504' <<<\"\$0\" && grep -q 'status=504' <<<\"\$1\"" "$r1" "$r2"
  check "naive retry: the user was charged TWICE (2 approved rows, 2 partner charges)" bash -c "[ $rows_naive -eq 2 ] && [ $((c1+c2)) -eq 2 ]"
  say "2. A safe client: it gets 504, and retries with the SAME key"
  local k="safe-$ts" a b c
  a=$(post "$k"); echo "first try:            $(tail -1 <<<"$a")"
  b=$(post "$k"); echo "retry (still running): $(head -1 <<<"$b") $(tail -1 <<<"$b")"
  sleep 8
  c=$(post "$k"); echo "retry (after it ends): $(head -1 <<<"$c") $(tail -1 <<<"$c")"
  local rows charged ref1 ref2; rows=$(psql_n "SELECT count(*) FROM payments WHERE idempotency_key='$k'"); charged=$(charges "$k")
  check "first attempt: 504 from the LB" has "status=504" "$a"
  check "retry while the first is still running: 409, status PENDING, nothing charged again" bash -c "grep -q 'status=409' <<<\"\$0\" && grep -q '\"PENDING\"' <<<\"\$0\"" "$b"
  check "retry after it finished: 200 with the original result (APPROVED, replayed)" bash -c "grep -q 'status=200' <<<\"\$0\" && grep -q '\"APPROVED\"' <<<\"\$0\" && grep -q '\"replayed\":true' <<<\"\$0\"" "$c"
  check "exactly one row and one partner charge for this key ($rows row, $charged charge)" bash -c "[ $rows -eq 1 ] && [ $charged -eq 1 ]"
  say "3. A double-click: two identical requests (same key) at the same moment, partner answering in 2 s"
  partner_switch off; partner_switch slow 2
  local kd="double-$ts"; post "$kd" > "$LAB/captures/dbl-1.txt" & post "$kd" > "$LAB/captures/dbl-2.txt" & wait
  local d; d=$(cat "$LAB"/captures/dbl-*.txt | grep -oE "status=[0-9]+" | sort | paste -sd' ' -); echo "responses: $d"
  local rowsd chd; rowsd=$(psql_n "SELECT count(*) FROM payments WHERE idempotency_key='$kd'"); chd=$(charges "$kd")
  check "one request created the payment (201), the other was told it is in progress (409)" equals "$d" "status=201 status=409"
  check "double-click: one row, one partner charge ($rowsd, $chd)" bash -c "[ $rowsd -eq 1 ] && [ $chd -eq 1 ]"
  say "Fix: partner normal, app timeout back to 5 s"
  do_fix
}
