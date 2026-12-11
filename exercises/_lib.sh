# Shared helpers for exercises. Each exercise file defines:
#   TITLE, SEGMENT, PROVES, CANNOT        (shown before it runs, and in the guide)
#   do_break, do_fix                      (deterministic: same break, same symptom, every time)
#   do_run                                (break -> evidence with checks -> fix -> confirm)
TOOLS=pulse-lab/client:part-1
LAB=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CHECKS_PASS=0; CHECKS_FAIL=0

say()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
cmd()  { printf '\033[2m$ %s\033[0m\n' "$*"; }           # show the command a learner would type
in_ns() { local from=$1; shift; docker run --rm --network "container:pulse-$from" -v "$LAB/state/pki/root.crt:/lab-root.crt:ro" -v "$LAB/captures:/captures" "$TOOLS" "$@"; }
client() { docker exec pulse-client "$@"; }
check() { # check "description" <condition command...>
  local d=$1; shift
  if "$@" >/dev/null 2>&1; then printf '  \033[32mCHECK OK\033[0m    %s\n' "$d"; CHECKS_PASS=$((CHECKS_PASS+1))
  else printf '  \033[31mCHECK FAILED\033[0m %s\n' "$d"; CHECKS_FAIL=$((CHECKS_FAIL+1)); fi
}
has()   { grep -qE -- "$1" <<<"$2"; }          # has PATTERN TEXT
equals(){ [ "$1" = "$2" ]; }
flush_resolver() { docker exec pulse-resolver unbound-control -c /lab/dns/unbound-users.conf flush "$1" >/dev/null; }
lb_cert() { cp "$LAB/state/pki/$1" "$LAB/state/pki/active/lb.pem"; docker kill -s USR2 pulse-lb >/dev/null; sleep 2; }
partner_switch() { # partner_switch NAME [VALUE] | partner_switch off
  if [ "$1" = off ]; then rm -f "$LAB"/state/partner-switch/*; else printf '%s' "${2:-on}" > "$LAB/state/partner-switch/$1"; fi
}
pay_from_client() { # one payment through the whole system; prints the response + status line
  client curl -sS --max-time "${1:-20}" -X POST https://api.example.com/v1/payments \
    -H 'Content-Type: application/json' -H "Idempotency-Key: ex-$(date +%s%N)" \
    -d '{"amount_minor": 4999, "currency": "INR"}' -w '\nstatus=%{http_code} total=%{time_total}s\n' 2>&1
}
# Exercise firewall rules: inserted at the top of an existing chain (an accept/drop in another
# base chain can't override this chain's verdict), tagged so they can be removed exactly.
nft_add() { # nft_add CONTAINER "FAMILY TABLE CHAIN" "RULE" TAG
  docker exec "pulse-$1" nft insert rule $2 $3 comment "\"exercise:$4\""; }
nft_del() { # nft_del CONTAINER "FAMILY TABLE CHAIN" TAG
  local h; for h in $(docker exec "pulse-$1" nft -a list chain $2 2>/dev/null | grep "exercise:$3" | awk '{print $NF}'); do
    docker exec "pulse-$1" nft delete rule $2 handle "$h"; done; }
lb_api() { docker exec pulse-lb sh -c "echo '$1' | socat stdio /tmp/haproxy.sock"; }
wait_lb_up() { # wait until all three app servers are UP in the LB
  for _ in $(seq 1 30); do [ "$(lb_api 'show servers state be_app' | awk 'NR>2 && $6==2' | wc -l)" -eq 3 ] && return 0; sleep 1; done; return 1; }
wait_serving() { # wait until requests through the LB are answered by all three app servers
  for _ in $(seq 1 40); do
    local out; out=$(client sh -c 'for i in 1 2 3 4 5 6; do curl -s -m 2 https://api.example.com/health; echo; done' 2>/dev/null)
    [ "$(grep -oE 'app[123]' <<<"$out" | sort -u | wc -l)" -eq 3 ] && return 0; sleep 1
  done; return 1; }
recreate_apps() { # recreate the app servers (picks up PARTNER_TIMEOUT_MS from the environment), wait until serving
  docker compose -f "$LAB/compose.yaml" up -d --wait app1 app2 app3 >/dev/null 2>&1; wait_serving; }
# Statistics over numbers on stdin (one per line): "median X (min, max, n)"
stats()  { sort -n | awk '{a[NR]=$1} END{ if(NR==0){print "n/a"; exit}; m=(NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2; printf "median %.2f ms (min %.2f, max %.2f, n=%d)", m, a[1], a[NR], NR}'; }
median() { sort -n | awk '{a[NR]=$1} END{ m=(NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2; printf "%.2f", m}'; }
now_utc() { docker exec pulse-client date -u +%Y-%m-%dT%H:%M:%S.%NZ; }   # precise timestamps, same on every host OS
app_admin() { # app_admin APP_IP PATH [curl args...]   (operator access from inside the network: the LB's namespace)
  local ip=$1 path=$2; shift 2; in_ns lb curl -sS -m 30 "$@" "http://$ip:8080$path"; }
pay_app() { # pay_app APP_IP KEY  -> body + status line (straight to one app server)
  in_ns lb curl -sS -m 40 -X POST "http://$1:8080/v1/payments" -H 'Content-Type: application/json' -H "Idempotency-Key: $2" \
    -d '{"amount_minor": 4999, "currency": "INR"}' -w '\nstatus=%{http_code} total=%{time_total}s\n' 2>&1; }
bgp_best() { docker exec pulse-rtr-a vtysh -c "show ip bgp 10.1.0.0/16" 2>/dev/null; }
regionb_get() { in_ns app1 curl -sS -m "${1:-3}" http://10.1.1.10:8080/health 2>&1; }
hops_to_b() { in_ns app1 traceroute -n -T -p 8080 -q 1 -w 1 -m 6 10.1.1.10 2>/dev/null | awk 'NR>1 && $2!="*"{print $2}' | paste -sd, -; }
peering() { docker exec pulse-rtr-a ip link set peer0 "$1"; }   # peering up|down (the private link, from router A's side)
is_best() { bgp_best | grep -A2 "$1 from $1" | grep -q best; }        # is_best NEXTHOP: is the path via NEXTHOP the chosen one?
wait_best() { for _ in $(seq 1 30); do is_best "$1" && return 0; sleep 0.5; done; return 1; }
