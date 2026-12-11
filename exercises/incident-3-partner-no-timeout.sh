TITLE="Incident 3 (lesson 1.8): payments hang, then 504: a partner call without a timeout"
SEGMENT="The three incidents, end to end (lesson 1.8)"
PROVES="the evidence chain from the LB to the partner shows the app waiting on a slow partner with no effective timeout, longer than the LB waits; a short partner timeout makes the app fail fast with a clear error instead of leaving users with a 504"
CANNOT="what the right timeout is: it comes from the partner's normal latency and our users' patience; and a timeout alone doesn't tell the user whether the charge went through (see idempotency-retry)"
do_break() { partner_switch slow 25; PARTNER_TIMEOUT_MS=120000 recreate_apps; }
do_fix()   { partner_switch off; recreate_apps; }
do_run() {
  do_break
  local since; since=$(now_utc)
  say "SYMPTOM: payments spin for 10 seconds, then fail"
  local p; p=$(pay_from_client 30); echo "$p" | tail -1
  say "EVIDENCE, top-down"
  echo "1-3. Name, TCP, TLS: fine (the client got a quick TLS connection and an HTTP answer from the LB)"
  local lb; lb=$(docker logs --since "$since" pulse-lb 2>&1 | grep 'POST .*/v1/payments' | tail -1); echo "4. LB log: $lb"
  local ss; ss=$(for a in app1 app2 app3; do in_ns $a ss -tn state established dst 203.0.113.200 2>/dev/null | tail -n +2; done | head -3)
  echo "5. App servers' open connections to the partner, still waiting:"; echo "$ss" | sed 's/^/   /'
  local pl; pl=$(docker logs --since "$since" pulse-partner 2>&1 | grep -m1 "waiting 25s"); echo "6. Partner log: $pl"
  say "DIAGNOSIS: the partner is slow (25 s), the app's partner timeout is 120 s, and the LB gives up at 10 s: 504"
  check "symptom: 504 after about 10 s" has "status=504 total=10\." "$p"
  check "the LB timed out waiting for the app (flags sH)" has " 504 .* sH-- " "$lb"
  check "an app server is still holding a connection to the partner" has "203\.0\.113\.200\]?:443" "$ss"
  check "the partner received the call and is slow (waiting 25 s)" has "waiting 25s" "$pl"
  say "FIX: give the partner call a short timeout (3 s), so the app fails fast"
  partner_switch slow 25; PARTNER_TIMEOUT_MS=3000 recreate_apps
  since=$(now_utc); p=$(pay_from_client 30); echo "$p" | tail -1
  local al; al=$(for a in app1 app2 app3; do docker logs --since "$since" pulse-$a 2>&1; done | grep -m1 -oE "HttpTimeoutException[^]]*"); echo "app log: $al"
  check "with the timeout: a clear error after about 3 s instead of a 504 at 10 s" has "status=500 total=3\." "$p"
  check "the app log names the cause: HttpTimeoutException" has "HttpTimeoutException" "$al"
  say "CONFIRM: when the partner recovers, payments succeed (the timeout stays in place)"
  partner_switch off; p=$(pay_from_client); echo "$p" | tail -1
  check "confirm: payment 201" has "status=201" "$p"
  say "Cleanup: the app's default partner timeout (5 s)"; do_fix
}
