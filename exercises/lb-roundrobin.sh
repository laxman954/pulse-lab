TITLE="Load balancer: requests are spread across the three app servers"
SEGMENT="Load balancer (lesson 1.5)"
PROVES="the LB sends successive requests to different healthy servers (round robin), and the app servers see the LB, not the user, as their client"
CANNOT="that the load is even under real traffic: with keep-alive and uneven request costs, per-server counts drift"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
do_run() {
  say "1. Six requests in a row"
  cmd "for i in 1 2 3 4 5 6; do curl -s https://api.example.com/health; done"
  local out; out=$(client sh -c 'for i in 1 2 3 4 5 6; do curl -s https://api.example.com/health; echo; done'); echo "$out"
  local n; n=$(grep -oE 'app[123]' <<<"$out" | sort -u | wc -l | tr -d ' ')
  say "2. The LB's log: which server took each one"
  docker logs --since 5s pulse-lb 2>&1 | grep -E "GET .*/health" | tail -6 | awk '{print $1, $5}'
  check "all three app servers answered" equals "$n" 3
  check "no server took two requests in a row" bash -c "! grep -oE 'app[123]' <<<\"\$0\" | uniq -d | grep -q ." "$out"
}
