#!/usr/bin/env bash
# lab pay: one "user taps Pay" request, and what every component saw.
set -uo pipefail
KEY="pay-$(date +%H%M%S)-$RANDOM"
since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
counters() { # rule comment -> packet count, for the rules this request should pass
  for r in inet-router core-router nat; do
    docker exec "pulse-$r" nft -a list ruleset 2>/dev/null | grep -E 'comment' | grep -E 'packets' |
      sed -E "s/.*packets ([0-9]+).*comment \"([^\"]+)\".*/$r|\2|\1/"
  done
}
before=$(counters)

echo "== 1. DNS (client asks its resolver)"
docker exec pulse-client dig api.example.com | sed -n '/^;; ->>HEADER/p;/^;; flags/p;/ANSWER SECTION/,/^$/p;/^;; SERVER/p'

echo "== 2. The request (client -> https://api.example.com)"
docker exec pulse-client curl -sS --max-time 10 -X POST https://api.example.com/v1/payments \
  -H 'Content-Type: application/json' -H "Idempotency-Key: $KEY" \
  -d '{"amount_minor": 4999, "currency": "INR"}' \
  -w '\n   http=%{http_version} status=%{http_code} | dns=%{time_namelookup}s tcp=%{time_connect}s tls=%{time_appconnect}s first_byte=%{time_starttransfer}s total=%{time_total}s\n   connected to %{remote_ip}:%{remote_port} from %{local_ip}:%{local_port}\n'
sleep 1

echo "== 3. Load balancer log"
docker logs --since "$since" pulse-lb 2>&1 | grep -E 'POST [^ ]*/v1/payments' | tail -1
echo "== 4. App server log"
for a in app1 app2 app3; do   # the LB may have sent it to any app server
  docker logs --since "$since" "pulse-$a" 2>&1 | grep "key=$KEY" | sed "s/^/($a) /"
done | tail -1
echo "== 5. NAT translation table (app -> partner)"
docker exec pulse-nat conntrack -L -p tcp --dport 443 2>/dev/null | grep 203.0.113.200 | tail -3
echo "== 6. Partner log (who it thinks called)"
docker logs --since "$since" pulse-partner 2>&1 | grep "$KEY" | tail -1
echo "== 7. Database"
docker exec pulse-db psql -U postgres -d payments -c \
  "SELECT id, idempotency_key, amount_minor, currency, status, partner_ref FROM payments WHERE idempotency_key = '$KEY';"
docker exec pulse-db psql -U postgres -d payments -c \
  "SELECT usename, client_addr, application_name, state, count(*) FROM pg_stat_activity WHERE usename = 'app' GROUP BY 1,2,3,4;"
echo "== 8. Firewall rules this request matched (packet counters: before -> after)"
after=$(counters)
join -t'|' -j1 <(awk -F'|' '{print $1"|"$2"|"$3}' <<<"$before" | sed 's/|/~/' | sort) \
               <(awk -F'|' '{print $1"|"$2"|"$3}' <<<"$after"  | sed 's/|/~/' | sort) |
  awk -F'|' '$3>$2 {split($1,a,"~"); printf "   %-12s %-48s %s -> %s\n", a[1], a[2], $2, $3}'
