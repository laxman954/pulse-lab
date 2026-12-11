TITLE="Firewall: stateful, replies get back in only because the firewall remembers the request"
SEGMENT="Firewall (lesson 1.3)"
PROVES="the core router allows replies only through connection tracking: remove the 'established' rule and the LB's connections to the apps fail, although the LB -> app rule is still there"
CANNOT="by itself which direction was blocked: the rule counters show requests matching 'LB -> app' while the replies land in the final drop rule"
do_break() { local h; h=$(docker exec pulse-core-router nft -a list chain inet lab forward | grep 'replies to allowed connections' | awk '{print $NF}'); docker exec pulse-core-router nft delete rule inet lab forward handle "$h"; }
do_fix()   { docker exec pulse-core-router nft -f /lab/nft/core-router.nft; }
do_run() {
  say "1. Break: delete the core router's 'ct state established,related accept' rule"
  local d0; d0=$(docker exec pulse-core-router nft list chain inet lab forward | grep 'everything else' | grep -oE 'packets [0-9]+' | awk '{print $2}')
  do_break
  docker exec pulse-core-router nft list chain inet lab forward | grep -E "accept|drop" | sed 's/^\s*/  /'
  # Wait until the LB has marked all three servers DOWN. (Before that, a request can go over an
  # already-open keep-alive connection: it gets out, its reply is dropped, and the user waits 10 s for a 504.)
  for _ in $(seq 1 30); do [ "$(lb_api 'show servers state be_app' | awk 'NR>2 && $6==2' | wc -l)" -eq 0 ] && break; sleep 1; done
  say "2. A request through the LB"
  local p; p=$(client curl -sS --max-time 15 -o /dev/null -w 'status=%{http_code} total=%{time_total}s' https://api.example.com/health 2>&1); echo "$p"
  say "3. Evidence on the core router: requests still match 'LB -> app'; the replies fall into the final drop"
  cmd "nft list chain inet lab forward"
  local cnt d1; cnt=$(docker exec pulse-core-router nft list chain inet lab forward | grep -E 'LB -> app|everything else'); echo "$cnt"
  d1=$(grep 'everything else' <<<"$cnt" | grep -oE 'packets [0-9]+' | awk '{print $2}')
  echo "'everything else' drop counter: $d0 before the break -> $d1 now"
  local lblog; lblog=$(docker logs --since 30s pulse-lb 2>&1 | grep -m1 -E "is DOWN"); echo "LB: $lblog"
  check "the user gets 503 (no app server is reachable)" has "status=503" "$p"
  check "replies were dropped: the final drop counter rose ($d0 -> $d1)" test "$d1" -gt "$d0"
  check "the LB marked app servers DOWN (Layer4 timeout: no SYN-ACK came back)" has "is DOWN, reason: Layer4 timeout" "$lblog"
  say "4. Fix: reload the core router's rules"
  do_fix; wait_lb_up; p=$(client curl -sS -o /dev/null -w 'status=%{http_code}' https://api.example.com/health); echo "$p"
  check "after the fix: 200" has "status=200" "$p"
}
