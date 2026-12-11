TITLE="NAT: the NAT forgets an idle connection, and the next request is reset"
SEGMENT="NAT (lesson 1.4; connections, lesson 1.7)"
PROVES="when the NAT no longer has a mapping for a connection (the key observable consequence of an expired idle timeout; simulated here), the app's next packet on its pooled connection leaves with a new NAT port; the partner doesn't know it and answers RST; the request fails"
CANNOT="from the app's error alone, that the NAT caused it: 'Connection reset' has many causes. The new port in the capture is the evidence"
do_break() { docker exec pulse-nat conntrack -D -p tcp --orig-src 10.0.2.10 --dport 443 >/dev/null 2>&1; }
do_fix()   { :; }   # the app opens a fresh connection on the next request
pay_app1() { in_ns lb curl -sS -m 20 -X POST http://10.0.2.10:8080/v1/payments -H "Content-Type: application/json" -H "Idempotency-Key: ex-$(date +%s%N)" -d '{"amount_minor":100,"currency":"INR"}' -w ' status=%{http_code}\n' 2>&1 | tail -c 140; }
do_run() {
  say "1. A payment through app1: its partner connection is now pooled (kept open)"
  echo "(sent from the LB's network straight to app1, so we know which app server it uses)"
  pay_app1
  local before; before=$(docker exec pulse-nat conntrack -L -p tcp --dport 443 2>/dev/null | grep ESTABLISHED | grep "src=10.0.2.10 " | tail -1); echo "$before"
  local oldport; oldport=$(grep -oE "dport=40[0-9]{3}" <<<"$before" | tail -1 | cut -d= -f2)
  say "2. Break: the NAT forgets app1's connection"
  echo "(SIMULATION of an expired mapping: we delete the NAT's conntrack entry, which reproduces the key observable"
  echo " consequence, that the NAT no longer knows the connection. It is not identical to a real timeout in every respect"
  echo " (no timer runs, nothing is logged by the NAT). Limitation: a real short per-connection idle timeout needs the"
  echo " nfnetlink_cttimeout kernel module, which a container can't load. Everything after this step is real behaviour.)"
  cmd "conntrack -D -p tcp --orig-src 10.0.2.10 --dport 443"
  do_break
  docker run -d --rm --name pulse-cap-idle --network container:pulse-nat "$TOOLS" tcpdump -n -l -i any 'host 203.0.113.200 and tcp[tcpflags] & (tcp-rst|tcp-syn) != 0' >/dev/null; sleep 1
  say "3. The next payment through app1 reuses its pooled connection"
  local p; p=$(pay_app1); echo "$p"
  sleep 1; local cap; cap=$(docker logs pulse-cap-idle 2>&1 | grep Flags); docker stop pulse-cap-idle >/dev/null; echo "$cap"
  local applog; applog=$(docker logs --since 10s pulse-app1 2>&1 | grep -E "^Caused by|IOException" | head -3); echo "$applog"
  local newport; newport=$(grep -oE "203\.0\.113\.10\.[0-9]+: Flags \[R" <<<"$cap" | head -1 | grep -oE "\.[0-9]+:" | tr -d .:)
  echo "NAT port before: $oldport · port the partner saw now: $newport"
  check "the payment fails: 500" has "status=500" "$p"
  check "the partner answers RST to a port it has never seen" has "wan0 +In +IP 203\.0\.113\.200\.443 > 203\.0\.113\.10\.[0-9]+: Flags \[R" "$cap"
  check "the RST is translated back to app1's pooled connection" has "pub0 +Out +IP 203\.0\.113\.200\.443 > 10\.0\.2\.10\.[0-9]+: Flags \[R" "$cap"
  check "the NAT used a different outside port than before ($oldport -> $newport)" test "$newport" != "$oldport"
  check "Java reports the reset" has "SocketException: Connection reset" "$applog"
  say "4. Recovery: the next request opens a fresh connection"
  p=$(pay_app1); echo "$p"
  check "after the reset: payment 201 on a new connection" has "status=201" "$p"
}
