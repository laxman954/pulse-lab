TITLE="TCP: a real connection reset (RST)"
SEGMENT="TCP and TLS (lessons 1.3, 1.7)"
PROVES="the other side actively killed the connection: a TCP RST arrived, seen both as the error and in a capture"
CANNOT="why the other side reset it (crash, overload, a middlebox, an idle timeout): look at that side's logs"
do_break() { partner_switch reset; }
do_fix()   { partner_switch off; }
do_run() {
  say "1. Break: the partner now resets every charge request (it closes with SO_LINGER 0, so the kernel sends RST)"
  do_break
  say "2. Call the partner from app1's network, capturing on the NAT's outside interface"
  docker run -d --rm --name pulse-cap-rst --network container:pulse-nat "$TOOLS" tcpdump -n -l -i wan0 'tcp[tcpflags] & tcp-rst != 0' >/dev/null
  sleep 1
  cmd "curl --cacert lab-root.crt -X POST https://api.partner.example/v1/charge     # from app1's network"
  local c rc; c=$(in_ns app1 curl -sS --cacert /lab-root.crt -X POST https://api.partner.example/v1/charge -d '{}' 2>&1); rc=$?; echo "$c"
  sleep 1; local cap; cap=$(docker logs pulse-cap-rst 2>&1 | grep -v "listening\|verbose"); docker stop pulse-cap-rst >/dev/null
  echo "capture on NAT wan0 (RST only):"; echo "$cap"
  check "curl: exit 56, 'Connection reset by peer'" bash -c "[ $rc -eq 56 ] && grep -q 'reset by peer' <<<'$c'"
  check "the capture shows a real RST from the partner (Flags [R])" has "203\.0\.113\.200\.443 > 203\.0\.113\.10\.[0-9]+: Flags \[R" "$cap"
  say "3. What the user sees when the app's partner call is reset"
  local p; p=$(pay_from_client); echo "$p"
  sleep 1; local applog; applog=$(for a in app1 app2 app3; do docker logs --since 20s pulse-$a 2>&1; done | grep -m1 -E "Connection reset")
  echo "app log: $applog"
  check "the payment fails with 500 (the app could not complete the partner call)" has "status=500" "$p"
  check "the app log names the reset" has "Connection reset" "$applog"
  say "4. Fix: partner back to normal"
  do_fix; p=$(pay_from_client); echo "$p" | tail -1
  check "after the fix: payment 201" has "status=201" "$p"
}
