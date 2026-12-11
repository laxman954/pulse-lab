TITLE="Retries: from a retry storm to bounded retries with backoff, jitter and one retrying layer"
SEGMENT="Connections: timeouts and retries (lesson 1.7)"
PROVES="how many calls reach a failing partner for the same 20 user actions: retries at two layers multiply (3 x 3 = 9 calls per action); one bounded retrying layer gives 3; exponential backoff spaces the retries but leaves them in synchronised waves; jitter spreads them out"
CANNOT="the right numbers for a real system: retry counts, backoff and timeouts depend on the dependency's capacity and the user's patience; and retries only help with failures that are temporary"
USERS=20
policy() { for ip in 10.0.2.10 10.0.2.11 10.0.2.12; do app_admin $ip "/admin/retry-policy?retries=$1&backoff_ms=$2&jitter=$3" -X POST >/dev/null; done; }
do_break() { partner_switch fail; }
do_fix()   { partner_switch off; policy 0 0 false; }
phase() { # phase LABEL CLIENT_ATTEMPTS RETRIES BACKOFF JITTER  -> sets CALLS, PEAK, SPAN
  policy "$3" "$4" "$5"; sleep 1
  local since; since=$(now_utc)
  docker exec -i pulse-client bash -s -- $USERS "$2" < "$LAB/exercises/_user.sh" > "$LAB/captures/storm-codes.txt"
  sleep 1
  local ts; ts=$(docker logs --since "$since" pulse-partner 2>&1 | grep -o '^[0-9:.]* partner: .*500 (switch)' | awk '{print $1}')
  CALLS=$(docker logs --since "$since" pulse-partner 2>&1 | grep -o '500 (switch)' | wc -l | tr -d ' ')
  # calls per 50 ms window, relative to the first call
  local ms; ms=$(awk -F'[:.]' '{print (($1*60+$2)*60+$3)*1000+$4}' <<<"$ts" | sort -n)
  local first; first=$(head -1 <<<"$ms")
  # busiest 25 ms window among the RETRIES only (the first $USERS calls are the users' first attempts, never delayed)
  PEAK=$(tail -n +$((USERS+1)) <<<"$ms" | awk -v f="$first" '{b=int(($1-f)/25); c[b]++} END{m=0; for(k in c) if(c[k]>m) m=c[k]; print m+0}')
  SPAN=$(( $(tail -1 <<<"$ms") - first ))
  printf '  %-58s partner calls: %3s  (%.1f per user action) · busiest 25 ms of retries: %2s calls · spread over %s ms\n' "$1" "$CALLS" "$(awk "BEGIN{print $CALLS/$USERS}")" "$PEAK" "$SPAN"
  printf '      timeline (calls per 50 ms): %s\n' "$(awk -v f="$first" '{b=int(($1-f)/50); c[b]++; if(b>m)m=b} END{for(i=0;i<=m&&i<24;i++) printf "%d ", c[i]+0; if(m>=24) printf "..."}' <<<"$ms")"
  # the wait before each retry, per user action (grouped by Idempotency-Key): first wait = attempt 2 - attempt 1
  WAITS=$(docker logs --since "$since" pulse-partner 2>&1 | grep '500 (switch)' | awk '{split($1,t,"[:.]"); ms=((t[1]*60+t[2])*60+t[3])*1000+t[4];
      match($0,/idempotency_key=[^ ]+/); k=substr($0,RSTART+16,RLENGTH-16); n[k]++; if(n[k]==1) f[k]=ms; else if(n[k]==2) print ms-f[k]}')
  WSD=$(awk '{s+=$1; q+=$1*$1; n++} END{ if(n<2){print 0; exit}; m=s/n; v=q/n-m*m; printf "%.1f", (v>0?sqrt(v):0)}' <<<"$WAITS")
  WMEAN=$(awk '{s+=$1; n++} END{ printf "%.0f", (n?s/n:0)}' <<<"$WAITS")
  [ -n "$WAITS" ] && printf '      wait before the first retry, per user action: mean %s ms, spread (standard deviation) %s ms\n' "$WMEAN" "$WSD"
}
do_run() {
  say "Break: the partner fails every charge (500). $USERS users pay at the same moment."
  do_break
  say "A. Retry storm: the client retries (3 attempts, a new key each time) AND each app server retries the partner (3 attempts), no waiting"
  phase "A. two retrying layers, no backoff" 3 2 0 false; local a_calls=$CALLS
  say "B. One retrying layer: the client does not retry; the app retries, bounded (3 attempts), still no waiting"
  phase "B. one layer, bounded" 1 2 0 false; local b_calls=$CALLS b_peak=$PEAK
  say "C. + exponential backoff: wait 100 ms, then 200 ms"
  phase "C. one layer + backoff (100, 200 ms)" 1 2 100 false; local c_calls=$CALLS c_peak=$PEAK c_sd=$WSD
  say "D. + full jitter: wait a random time between 0 and the backoff"
  phase "D. one layer + backoff + full jitter" 1 2 100 true; local d_calls=$CALLS d_peak=$PEAK d_sd=$WSD
  check "A: two layers multiply: 3 x 3 = 9 calls per user action ($a_calls = $((USERS*9)))" equals "$a_calls" $((USERS*9))
  check "B: one bounded layer: 3 calls per user action ($b_calls = $((USERS*3)))" equals "$b_calls" $((USERS*3))
  check "C and D: backoff and jitter don't change the count, only the timing ($c_calls, $d_calls)" bash -c "[ $c_calls -eq $((USERS*3)) ] && [ $d_calls -eq $((USERS*3)) ]"
  check "C: without jitter every action waits almost the same time before retrying (spread $c_sd ms < 12 ms)" awk "BEGIN{exit !($c_sd < 12)}"
  check "D: jitter spreads the waits widely (spread $d_sd ms > 20 ms, and more than twice C's $c_sd ms)" awk "BEGIN{exit !($d_sd > 20 && $d_sd > 2*$c_sd)}"
  say "Fix: partner healthy, retry policy back to the default (no retries)"
  do_fix; local p; p=$(pay_from_client); echo "$p" | tail -1
  check "after the fix: payment 201" has "status=201" "$p"
}
