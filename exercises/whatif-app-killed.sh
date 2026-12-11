TITLE="What if an app server dies while users are paying? Predict first"
SEGMENT="What if...? (lessons 1.5, 1.8)"
PROVES="under steady traffic, killing one of three app servers affects only requests in the window before the health checks mark it down; in our tested setup (HAProxy 3.2, this lab's settings) the LB retried those requests elsewhere, so users saw delays rather than errors; after the server is marked down, requests are fast again"
CANNOT="the exact number of failed requests in production: it depends on traffic, health-check interval and the LB's retry settings (ours: checks every 2 s, down after 2 failures, HAProxy's default retries)"
do_break() { docker kill pulse-app2 >/dev/null; }
do_fix()   { docker start pulse-app2 >/dev/null; docker compose -f "$LAB/compose.yaml" up -d --wait app2 >/dev/null 2>&1; wait_serving; }
do_run() {
  say "PREDICT: 4 users each send a request every 0.2 s for 16 s; after 5 s one of the three app servers dies. How many fail, and for how long?"
  local f="$LAB/captures/whatif-load.txt"
  docker exec pulse-client bash -c 'end=$(( $(date +%s) + 16 )); for w in 1 2 3 4; do (while [ $(date +%s) -lt $end ]; do
      c=$(curl -s -o /dev/null -m 10 -w "%{http_code} %{time_total}" https://api.example.com/health); echo "$(date +%s.%N | cut -c1-14) $c"; sleep 0.2; done) & done; wait' > "$f" &
  local load=$!; sleep 5; local tk; tk=$(docker exec pulse-client date +%s.%N | cut -c1-14)
  say "RUN: app2 is killed"; do_break; wait $load
  local n bad lastbad; n=$(wc -l < "$f" | tr -d ' '); bad=$(awk '$2!=200' "$f" | wc -l | tr -d ' '); lastbad=$(awk '$2!=200{t=$1} END{print t}' "$f")
  local window; window=$(awk -v k="$tk" -v l="$lastbad" 'BEGIN{ if (l=="") print "none"; else printf "%.1f", l-k }')
  local tail_ok; tail_ok=$(awk -v k="$tk" '$1 > k+9 && $2!=200' "$f" | wc -l | tr -d ' ')
  local down; down=$(docker logs --since 30s pulse-lb 2>&1 | grep -m1 "app2 is DOWN" | cut -c1-110)
  say "OBSERVE"
  echo "$n requests, $bad not 200; last failure ${window} s after the kill"; echo "LB: $down"
  awk '$2!=200{print "  failed: " $2}' "$f" | sort | uniq -c
  # column 1 is when a request finished, column 3 its duration: judge each request by when it STARTED
  local slow maxt; slow=$(awk -v k="$tk" '($1-$3)>k-1 && ($1-$3)<k+9 && $3>1' "$f" | wc -l | tr -d ' '); maxt=$(awk '{if($3>m)m=$3} END{printf "%.2f", m}' "$f")
  local after; after=$(awk -v k="$tk" '($1-$3)>k+9 && $3>1' "$f" | wc -l | tr -d ' ')
  echo "requests slower than 1 s that started right after the kill: $slow (slowest: ${maxt} s); started 9 s or more after it: $after"
  check "the load really ran ($n requests)" test "$n" -ge 100
  check "the LB marked app2 DOWN" has "app2 is DOWN" "$down"
  check "failures (if any) stop within 9 s of the kill" bash -c "[ '$window' = none ] || awk 'BEGIN{exit !($window < 9)}'"
  check "from 9 s after the kill, every request succeeds ($tail_ok failures)" equals "$tail_ok" 0
  check "the kill was felt: failures or slow (> 1 s) requests right after it ($bad failed, $slow slow)" test $((bad + slow)) -ge 1
  check "requests started 9 s or more after the kill are fast ($after slow)" equals "$after" 0
  say "RECOVER"; do_fix
  check "app2 serves again" has "app2" "$(client sh -c 'for i in 1 2 3; do curl -s https://api.example.com/health; done')"
}
