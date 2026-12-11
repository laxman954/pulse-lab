#!/usr/bin/env bash
# lab verify: prove the topology is enforced, not just drawn.
#  1. Routes: every component's routing table is the one in the reference system.
#  2. Paths: traffic between subnets really passes through our routers (TCP traceroute, hop by hop).
#  3. Allowed paths work; prohibited paths fail, and fail the expected way:
#       timeout  = a firewall dropped it          no-route = no router path exists at all
#       refused  = something answered (for a prohibited path, that means isolation has a gap)
#   Paths with no route are checked as "blocked": a router answers "network unreachable" (ICMP), but Linux
#   rate-limits those ICMP errors (net.ipv4.icmp_ratelimit, 1 s), so quick repeated probes may see a timeout instead.
# Probes run in a throwaway tools container that shares the component's network namespace,
# so the component's own image needs no extra tools.
set -uo pipefail
TOOLS=pulse-lab/client:part-1
pass=0; fail=0
ok()  { printf '  \033[32mPASS\033[0m  %s\n' "$*"; pass=$((pass+1)); }
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$*"; fail=$((fail+1)); }
in_ns() { local from=$1; shift; docker run --rm --network "container:pulse-$from" "$TOOLS" "$@"; }

classify() { # $1 = nc exit code, $2 = nc output
  if [ "$1" -eq 0 ]; then echo open
  elif grep -qi "refused" <<<"$2"; then echo refused
  elif grep -qiE "no route|unreachable" <<<"$2"; then echo no-route
  elif grep -qiE "timed out|timeout" <<<"$2"; then echo timeout
  else echo "other($2)"; fi
}
probe() { # from ip port expect label   (expect: open | timeout | no-route | blocked = timeout or no-route)
  local from=$1 ip=$2 port=$3 expect=$4 label=$5 out rc got
  out=$(in_ns "$from" nc -vz -w 2 "$ip" "$port" 2>&1); rc=$?
  got=$(classify "$rc" "$out")
  if [ "$got" = "$expect" ] || { [ "$expect" = blocked ] && [[ $got =~ ^(timeout|no-route)$ ]]; }; then
    ok "$(printf '%-52s %-9s (%s)' "$label" "$expect" "$got")"
  else
    bad "$(printf '%-52s expected %s, got %s' "$label" "$expect" "$got")"
  fi
}
route_is() { # component expected-default-gateway
  local got; got=$(docker exec "pulse-$1" ip route show default 2>/dev/null | awk '{print $3}')
  if [ "$got" = "$2" ]; then ok "$(printf '%-52s default via %s' "$1" "$2")"; else bad "$1: default via '${got:-none}', expected $2"; fi
}
no_default() {
  local got; got=$(docker exec "pulse-$1" ip route show default 2>/dev/null)
  if [ -z "$got" ]; then ok "$(printf '%-52s no default route' "$1")"; else bad "$1 has a default route: $got"; fi
}
hops() { # from ip port expected-hops-csv label
  local from=$1 ip=$2 port=$3 want=$4 label=$5 got
  got=$(in_ns "$from" traceroute -n -T -p "$port" -q 1 -w 1 -m 6 "$ip" 2>/dev/null | awk 'NR>1 && $2!="*"{print $2}' | paste -sd, -)
  if [ "$got" = "$want" ]; then ok "$(printf '%-52s %s' "$label" "$got")"; else bad "$label: hops $got, expected $want"; fi
}

echo "== 1. Routing tables"
route_is client            198.51.100.1
route_is resolver          198.51.100.1
route_is dns-auth          203.0.113.1
route_is partner           203.0.113.1
route_is lb                203.0.113.1
route_is nat               203.0.113.1
route_is core-router       10.0.1.10
route_is resolver-internal 10.0.1.10
route_is app1              10.0.2.1
route_is app2              10.0.2.1
route_is app3              10.0.2.1
route_is jclient           198.51.100.1
route_is db                10.0.3.1
no_default inet-router
no_default rtr-a
no_default rtr-b
route_is app-b             10.1.1.1
if docker exec pulse-inet-router ip route | grep -q '^10\.'; then bad "internet router has a route into 10.0.0.0/8"; else ok "$(printf '%-52s none' 'internet router: routes into 10.0.0.0/8')"; fi

echo "== 2. Traffic passes through the routers (TCP traceroute, hop by hop)"
hops client 203.0.113.50 443  "198.51.100.1,203.0.113.50"          "client -> LB: via the internet router"
hops lb     10.0.2.10    8080 "10.0.1.1,10.0.2.10"                  "LB -> app: via the core router"
hops app1   10.0.3.10    5432 "10.0.2.1,10.0.3.10"                  "app -> database: via the core router"
hops app1   203.0.113.200 443 "10.0.2.1,10.0.1.10,203.0.113.200"    "app -> partner: via the core router, then the NAT"

echo "== 2b. BGP sessions (router A)"
bs=$(docker exec pulse-rtr-a vtysh -c "show bgp summary" 2>/dev/null | grep -cE '^10\.255\.[01]\.2 .* 1 +1 ')
[ "$bs" = 2 ] && ok "$(printf '%-52s %s' 'BGP: peering + VPN sessions established' '2 of 2, 1 prefix each')" || bad "BGP sessions established: $bs of 2"
echo "== 3a. Allowed paths"
probe client            203.0.113.50  443  open "client -> LB :443 (TCP)"
probe resolver          203.0.113.53  53   open "user resolver -> authoritative DNS :53"
probe lb                10.0.2.10     8080 open "LB -> app1 :8080"
probe lb                10.0.2.11     8080 open "LB -> app2 :8080"
probe lb                10.0.2.12     8080 open "LB -> app3 :8080"
probe app1              10.0.3.10     5432 open "app -> database :5432"
probe app1              10.0.1.53     53   open "app -> internal resolver :53"
probe app1              203.0.113.200 443  open "app -> partner :443 (via NAT)"
probe resolver-internal 203.0.113.53  53   open "internal resolver -> authoritative DNS (via NAT)"
probe app1              10.0.2.100    4318 open "app -> Jaeger (trace export, OTLP :4318)"
probe app1              10.1.1.10     8080 open "app -> region B app (via rtr-a, BGP route)"
v=$(docker exec pulse-client curl -sS -o /dev/null -w '%{http_code}' -X POST https://api.example.com/admin/measure 2>&1)
[ "$v" = 403 ] && ok "$(printf '%-52s %s' 'client -> LB /admin (management endpoints)' "refused (403)")" || bad "client -> LB /admin: got '$v', expected 403"
v=$(docker exec pulse-client curl -sS -o /dev/null --http3-only -w '%{http_version}' --max-time 5 https://api.example.com/health 2>&1)
[ "$v" = 3 ] && ok "$(printf '%-52s HTTP/%s' 'client -> LB :443 (UDP, HTTP/3 over QUIC)' "$v")" || bad "client -> LB over HTTP/3: got '$v'"
a=$(docker exec pulse-client dig +short api.example.com 2>&1)
[ "$a" = 203.0.113.50 ] && ok "$(printf '%-52s %s' 'client resolves api.example.com' "$a")" || bad "client resolves api.example.com: '$a'"
a=$(in_ns app1 dig +short @10.0.1.53 api.partner.example 2>&1)
[ "$a" = 203.0.113.200 ] && ok "$(printf '%-52s %s' 'app resolves api.partner.example (internal resolver)' "$a")" || bad "app resolves api.partner.example: '$a'"

echo "== 3b. Prohibited paths (each must fail, and fail the expected way)"
probe client  10.0.2.10     8080  blocked  "client -> app directly (bypassing the LB)"
probe client  10.0.3.10     5432  blocked  "client -> database"
probe client  10.0.1.5      443   blocked  "client -> LB private side"
probe client  10.0.1.53     53    blocked  "client -> internal resolver"
probe client  203.0.113.200 443   timeout  "client -> partner :443"
probe client  203.0.113.10  443   timeout  "client -> NAT public side :443"
probe client  203.0.113.10  40000 timeout  "client -> NAT public side :40000"
probe client  203.0.113.50  22    timeout  "client -> LB :22"
probe client  203.0.113.50  8080  timeout  "client -> LB :8080"
probe client  198.51.100.1  22    timeout  "client -> internet router :22"
probe lb      10.0.3.10     5432  timeout  "LB -> database"
probe lb      10.0.2.10     22    timeout  "LB -> app :22 (only :8080 allowed)"
probe app1    10.0.1.5      443   timeout  "app -> LB private side"
probe app1    203.0.113.200 80    timeout  "app -> internet :80 (only :443 allowed)"
probe db      203.0.113.200 443   timeout  "database -> internet"
probe db      10.0.2.10     8080  timeout  "database -> app"
probe jclient 10.0.2.11     8080  blocked  "Java client -> app2 directly"
probe jclient 203.0.113.200 443   timeout  "Java client -> partner"
probe client  10.0.2.100    4318  blocked  "client -> Jaeger"
probe client  10.1.1.10     8080  blocked  "client -> region B app"
probe client  203.0.113.20  179   timeout  "client -> rtr-a BGP port (internet side)"
probe app-b   10.0.2.10     8080  timeout  "region B -> app (region B can't start connections)"
probe lb      10.1.1.10     8080  blocked  "LB -> region B (only app servers may)"
probe resolver-internal 203.0.113.200 443 timeout "internal resolver -> internet :443"
probe partner 203.0.113.10  40000 timeout  "partner -> NAT (new inbound connection)"
probe partner 10.0.2.10     8080  blocked  "partner -> app"
probe partner 203.0.113.50  22    timeout  "partner -> LB :22"

echo "== 3c. Isolation from the host and the real internet"
echo "   (Jaeger is the one exception by design: its UI is on the operator-only mgmt network, published on 127.0.0.1)"
jp=$(docker port pulse-jaeger 2>/dev/null | tr '\n' ' ')
if [ "$jp" = "16686/tcp -> 127.0.0.1:16686 " ]; then ok "$(printf '%-52s %s' "Jaeger UI published on the Mac's loopback only" "$jp")"; else bad "Jaeger UI publishing: '$jp' (expected only 127.0.0.1:16686)"; fi
probe client  198.51.100.254 22   blocked  "client -> Docker bridge gateway (the VM)"
probe app1    10.0.2.254     22   blocked  "app -> Docker bridge gateway (the VM)"
probe db      10.0.3.254     22   blocked  "database -> Docker bridge gateway (the VM)"
for c in client jclient resolver dns-auth partner lb nat inet-router core-router resolver-internal app1 app2 app3 db rtr-a rtr-b app-b; do
  probe "$c" 1.1.1.1 443 blocked "$c -> real internet (1.1.1.1:443)"
done

echo
echo "lab verify: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
