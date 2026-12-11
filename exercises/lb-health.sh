TITLE="Load balancer: a failed server is taken out by health checks, and put back"
SEGMENT="Load balancer (lesson 1.5)"
PROVES="the LB checks each server every 2 s; after 2 failures it stops sending traffic there, and after 2 successes it sends traffic again. Users keep getting answers from the other servers"
CANNOT="that the server is healthy for real requests: /health only proves the app answers, not that its database or partner calls work"
do_break() { docker stop pulse-app2 >/dev/null; }
do_fix()   { docker start pulse-app2 >/dev/null; wait_lb_up; }
servers() { lb_api 'show servers state be_app' | awk 'NR>2 && $4!=""{s=($6==2)?"UP":"DOWN"; printf "%s=%s ", $4, s} END{print ""}'; }
do_run() {
  say "1. All three servers UP"; servers
  say "2. Break: app2 stops"
  local t0; t0=$(date +%s); do_break
  for _ in $(seq 1 20); do servers | grep -q "app2=DOWN" && break; sleep 0.5; done
  echo "after $(( $(date +%s) - t0 )) s: $(servers)"
  docker logs --since 30s pulse-lb 2>&1 | grep -m1 "app2 is DOWN"
  local out; out=$(client sh -c 'for i in 1 2 3 4 5 6; do curl -s -w " %{http_code}" https://api.example.com/health; echo; done'); echo "$out"
  check "the LB marked app2 DOWN" bash -c "docker logs --since 60s pulse-lb 2>&1 | grep -q 'app2 is DOWN'"
  check "every request still answered 200" bash -c "[ \$(grep -c ' 200' <<<\"\$0\") -eq 6 ]" "$out"
  check "app2 got none of them" bash -c "! grep -q app2 <<<\"\$0\"" "$out"
  say "3. Fix: app2 starts again; the LB puts it back after 2 good checks"
  do_fix; servers
  docker logs --since 60s pulse-lb 2>&1 | grep -m1 "app2 is UP"
  out=$(client sh -c 'for i in 1 2 3; do curl -s https://api.example.com/health; echo; done'); echo "$out"
  check "app2 serves traffic again" has "app2" "$out"
}
