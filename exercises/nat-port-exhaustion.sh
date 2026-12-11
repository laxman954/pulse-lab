TITLE="NAT: port exhaustion, new connections fail while old ones keep working"
SEGMENT="NAT (lesson 1.4)"
PROVES="the NAT can only have as many simultaneous connections to one destination (address + port) as it has outside ports; when they're all in use, new connections get no answer"
CANNOT="from the client, that ports ran out: it just sees a timeout. The NAT's table (and its counters) are the evidence"
RANGE="40995-40999"
do_break() { # shrink the NAT's port range to 5 ports (and avoid ports already in use)
  local h; h=$(docker exec pulse-nat nft -a list chain ip nat postrouting | grep 'fixed port range' | awk '{print $NF}')
  docker exec pulse-nat nft replace rule ip nat postrouting handle "$h" oifname wan0 ip saddr 10.0.0.0/16 meta l4proto '{ tcp, udp }' counter snat to "203.0.113.10:$RANGE" comment '"source NAT, fixed port range (exercise: 5 ports)"'
}
do_fix() { docker rm -f pulse-hold1 pulse-hold2 pulse-hold3 pulse-hold4 pulse-hold5 >/dev/null 2>&1; docker exec pulse-nat nft -f /lab/nft/nat.nft; }
pay_via() { in_ns lb curl -sS -m 20 -X POST "http://$1:8080/v1/payments" -H "Content-Type: application/json" -H "Idempotency-Key: ex-$(date +%s%N)" -d '{"amount_minor":100,"currency":"INR"}' -w ' status=%{http_code} total=%{time_total}s\n' 2>&1 | tail -c 150; }
do_run() {
  say "0. Before the break: one payment through app2, so app2 has a pooled (open) partner connection"
  pay_via 10.0.2.11
  say "1. Break: the NAT now has only 5 outside ports ($RANGE)"
  do_break; docker exec pulse-nat nft list chain ip nat postrouting | grep "fixed port range"
  say "2. Five long-lived connections from app3's network to the partner use all five ports"
  for i in 1 2 3 4 5; do docker run -d --rm --name pulse-hold$i --network container:pulse-app3 "$TOOLS" sh -c "sleep 120 | openssl s_client -quiet -connect 203.0.113.200:443 >/dev/null 2>&1" >/dev/null; done
  sleep 3
  local ct; ct=$(docker exec pulse-nat conntrack -L -p tcp --dport 443 2>/dev/null | grep ESTABLISHED | grep -cE "dport=4099[5-9]"); echo "NAT entries using the 5 ports: $ct"
  local f0; f0=$(docker exec pulse-nat conntrack -S | grep -oE "insert_failed=[0-9]+" | cut -d= -f2 | awk '{s+=$1} END{print s+0}')
  say "3. A sixth, new connection"
  cmd "curl --connect-timeout 5 https://api.partner.example/health     # from app3's network"
  local t0 c rc; t0=$(date +%s); c=$(in_ns app3 curl -sS -o /dev/null --connect-timeout 5 --cacert /lab-root.crt https://api.partner.example/health 2>&1); rc=$?
  echo "$c   (exit $rc after $(( $(date +%s) - t0 )) s)"
  say "4. Payments during exhaustion (sent straight to one app server from the LB's network)"
  echo "app2 reuses its pooled connection, which already has a NAT port:"
  local p2; p2=$(pay_via 10.0.2.11); echo "$p2"
  say "5. The NAT's own evidence: connections it could not translate"
  cmd "conntrack -S      # per-CPU counters: insert_failed / drop rise when no outside port is free"
  local st f1; st=$(docker exec pulse-nat conntrack -S); echo "$st" | sed -E 's/ (found|invalid|insert|early_drop|error|search_restart|clash_resolve|chaintoolong)=[0-9]+//g'
  f1=$(grep -oE "insert_failed=[0-9]+" <<<"$st" | cut -d= -f2 | awk '{s+=$1} END{print s+0}')
  check "all 5 outside ports are in use" equals "$ct" 5
  check "the 6th new connection gets no answer: curl exit 28 (timeout)" equals "$rc" 28
  check "app2, on its existing connection: payment still 201" has "status=201" "$p2"
  check "the NAT counted failed translations (insert_failed $f0 -> $f1)" test "$f1" -gt "$f0"
  say "6. Fix: release the 5 connections and restore the 1000-port range"
  do_fix; c=$(in_ns app1 curl -sS -o /dev/null -w '%{http_code}' --cacert /lab-root.crt https://api.partner.example/health 2>&1); echo "new connection: $c"
  check "after the fix: new connections work (200)" equals "$c" 200
}
