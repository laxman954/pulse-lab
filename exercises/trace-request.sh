TITLE="Tracing: following one payment across the LB, the app, the database and the partner"
SEGMENT="Debugging (lesson 1.8: trace IDs)"
PROVES="one trace ID, created by the client in a W3C traceparent header, is carried through the LB (its log), continued by the app (spans for the request, the database statements and the partner call, in Jaeger) and passed on to the partner (its log, with the app's partner-call span as parent); the spans show where the app's time went"
CANNOT="anything a component doesn't report: the LB and the partner send no spans here, so their internal time, and the network time between components, appear only as gaps or in their own logs; and a trace that wasn't sampled or exported simply isn't there"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
jaeger() { curl -s "http://127.0.0.1:16686/api/traces/$1"; }
jqt() { docker run --rm -i "$TOOLS" jq -r "$1"; }
do_run() {
  local tid sid; tid=$(openssl rand -hex 16); sid=$(openssl rand -hex 8)
  local tp="00-$tid-$sid-01"
  say "1. The client starts a trace: traceparent = $tp"
  cmd "curl -H 'traceparent: $tp' -X POST https://api.example.com/v1/payments ..."
  local since; since=$(now_utc)
  client curl -sS -o /dev/null -w 'status=%{http_code} total=%{time_total}s\n' -X POST https://api.example.com/v1/payments \
    -H "traceparent: $tp" -H 'Content-Type: application/json' -H "Idempotency-Key: trace-$tid" -d '{"amount_minor": 4999, "currency": "INR"}'
  sleep 6   # spans are exported in batches
  say "2. The LB's log line (the trace ID is captured in {...})"
  local lb; lb=$(docker logs --since "$since" pulse-lb 2>&1 | grep "$tid" | tail -1); echo "$lb"
  say "3. The app's spans, from Jaeger's API (also visible at http://localhost:16686/trace/$tid)"
  local tr; tr=$(jaeger "$tid")
  jqt '.data[0] as $t | $t.spans | sort_by(.startTime) | .[] | ( . as $s | ($s.startTime - ($t.spans|map(.startTime)|min))/1000 | floor ) as $off
       | "  +\($off) ms  \(.duration/1000|.*100|round/100) ms  \(.operationName)  [span \(.spanID), parent \((.references[0].spanID) // "-")]"' <<<"$tr"
  say "4. The partner's log line"
  local pl; pl=$(docker logs --since "$since" pulse-partner 2>&1 | grep "$tid" | tail -1); echo "$pl"
  local nspans server_parent client_span partner_parent
  nspans=$(jqt '.data[0].spans | length' <<<"$tr")
  server_parent=$(jqt '.data[0].spans[] | select(.operationName | test("^POST /v1/payments")) | .references[0].spanID' <<<"$tr")
  client_span=$(jqt '.data[0].spans[] | select(.operationName == "POST") | .spanID' <<<"$tr" | head -1)
  partner_parent=$(grep -oE "traceparent=00-$tid-[0-9a-f]{16}" <<<"$pl" | cut -d- -f3)
  check "the LB log carries the trace ID" has "$tid" "$lb"
  check "Jaeger has the trace: request, database and partner-call spans ($nspans spans)" test "$nspans" -ge 4
  check "the app continued the client's trace: its request span's parent is the client's span ($server_parent)" equals "$server_parent" "$sid"
  check "the partner received the same trace ID" has "traceparent=00-$tid-" "$pl"
  check "the partner's parent span is exactly the app's partner-call span ($partner_parent = $client_span)" equals "$partner_parent" "$client_span"
  echo "(Gaps between spans, the LB's own time and the partner's internal time are not in the trace: see CANNOT PROVE.)"
}
