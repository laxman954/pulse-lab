TITLE="Load balancer (deeper): a spoofed X-Forwarded-For header"
SEGMENT="Load balancer (lesson 1.5)"
PROVES="the LB adds the real client address as its own X-Forwarded-For header line and keeps the client's forged line in front of it; code that reads the header the usual way (getHeader) gets the forged value"
CANNOT="the user's real address beyond our LB if other proxies sit in front: trust only the entry your own LB added (the last one), or have the LB replace the header"
do_break() { echo "(the 'break' is a client that sends a fake X-Forwarded-For header)"; }
do_fix()   { :; }
do_run() {
  local key="xff-$(date +%s)"
  say "1. A payment with a forged header claiming to come from 192.0.2.66"
  cmd "curl -H 'X-Forwarded-For: 192.0.2.66' -X POST https://api.example.com/v1/payments ..."
  client curl -sS -o /dev/null -w 'status=%{http_code}\n' -X POST https://api.example.com/v1/payments -H 'Content-Type: application/json' -H "Idempotency-Key: $key" -H 'X-Forwarded-For: 192.0.2.66' -d '{"amount_minor": 100, "currency": "INR"}'
  sleep 1; local log; log=$(for a in app1 app2 app3; do docker logs --since 10s pulse-$a 2>&1; done | grep "key=$key"); echo "app log: $log"
  check "getHeader() returns the forged value (192.0.2.66)" has "xff=192\.0\.2\.66 " "$log"
  check "all header lines: the forged one first, then the real address our LB added" has "xff_all=\[192\.0\.2\.66 \| 198\.51\.100\.20\]" "$log"
  check "the connection itself still comes from the LB (10.0.1.5)" has "from=10\.0\.1\.5 " "$log"
}
