TITLE="Connections: cold vs warm, each cost measured on its own"
SEGMENT="Connections (lesson 1.7; the M1 cold/warm observation)"
PROVES="how much each first-time cost adds, measured separately and repeated: a DNS lookup the resolver must fetch vs one it has cached; a new TCP connection; a TLS handshake; reusing a connection (no new TCP or TLS); borrowing a pooled database connection vs opening a new one; a partner call on a reused vs a new connection"
CANNOT="what a particular user will see: real costs depend on distance (here the 'internet' is a few metres of virtual cable), load and the JVM's warm-up, which these isolated measurements deliberately leave out"
N=10
do_break() { echo "(measurement only: nothing to break)"; }
do_fix()   { :; }
curl_w() { client curl -sS -o /dev/null --http2 -w '%{time_namelookup} %{time_connect} %{time_appconnect} %{time_total} %{num_connects}\n' "$@" 2>/dev/null; }
col() { awk -v c="$1" '{printf "%.3f\n", $c*1000}'; }                  # column -> ms
diffcol() { awk -v a="$1" -v b="$2" '{printf "%.3f\n", ($a-$b)*1000}'; } # column a - column b -> ms
do_run() {
  say "A. Client side: $N repeats each (curl -w timings; the client has no DNS cache of its own, so every request asks the resolver)"
  local cold warm reuse
  cmd "unbound-control flush api.example.com; curl -w '%{time_namelookup} ...' https://api.example.com/health   # x$N"
  cold=$(for i in $(seq 1 $N); do flush_resolver api.example.com; curl_w https://api.example.com/health; done)
  warm=$(for i in $(seq 1 $N); do curl_w https://api.example.com/health; done)
  cmd "curl https://api.example.com/health https://api.example.com/health   # two requests, one connection (x$N)"
  reuse=$(for i in $(seq 1 $N); do curl_w https://api.example.com/health https://api.example.com/health | tail -1; done)
  local dns_cold dns_warm tcp tls rq_new rq_reused
  dns_cold=$(col 1 <<<"$cold" | stats); dns_warm=$(col 1 <<<"$warm" | stats)
  tcp=$(diffcol 2 1 <<<"$warm" | stats); tls=$(diffcol 3 2 <<<"$warm" | stats)
  rq_new=$(col 4 <<<"$warm" | stats); rq_reused=$(col 4 <<<"$reuse" | stats)
  printf '  %-46s %s\n' "DNS, resolver must fetch (cache flushed)" "$dns_cold" "DNS, resolver has it cached" "$dns_warm" \
    "TCP connect (new connection)" "$tcp" "TLS handshake (new connection)" "$tls" \
    "whole request, new connection" "$rq_new" "whole request, reused connection" "$rq_reused"
  local newconns; newconns=$(awk '{s+=$5} END{print s}' <<<"$reuse")
  echo "  new connections opened by the second request of each pair: $newconns of $N"
  say "B. Inside app1, on a warm JVM (lab-only /admin/measure, $N repeats each, after a warm-up round)"
  cmd "curl -X POST http://10.0.2.10:8080/admin/measure?n=$N     # from inside the network; the LB refuses /admin"
  app_admin 10.0.2.10 "/admin/measure?n=3" -X POST >/dev/null
  local m; m=$(app_admin 10.0.2.10 "/admin/measure?n=$N" -X POST)
  local acq newdb pre pnew
  acq=$(jq_list "$m" pool_acquire_ms | stats); newdb=$(jq_list "$m" db_new_connection_ms | stats)
  pre=$(jq_list "$m" partner_reused_ms | stats); pnew=$(jq_list "$m" partner_new_connection_ms | stats)
  printf '  %-46s %s\n' "DB: borrow a pooled connection (HikariCP)" "$acq" "DB: open a new connection (TCP + auth)" "$newdb" \
    "partner call, reused connection" "$pre" "partner call, new connection (Java: new client + TCP + TLS)" "$pnew"
  say "C. The partner connection from app1's network, broken down (curl -w, $N repeats)"
  local pc; pc=$(for i in $(seq 1 $N); do in_ns app1 curl -sS -o /dev/null --cacert /lab-root.crt -w '%{time_namelookup} %{time_connect} %{time_appconnect} %{time_total} %{num_connects}\n' https://api.partner.example/health; done)
  printf '  %-46s %s\n' "DNS (internal resolver)" "$(col 1 <<<"$pc" | stats)" "TCP connect, through core router + NAT" "$(diffcol 2 1 <<<"$pc" | stats)" \
    "TLS handshake with the partner" "$(diffcol 3 2 <<<"$pc" | stats)"
  local mdc mdw mtcp mtls macq mnew mpre mpnew
  mdc=$(col 1 <<<"$cold" | median); mdw=$(col 1 <<<"$warm" | median); mtls=$(diffcol 3 2 <<<"$warm" | median)
  macq=$(jq_list "$m" pool_acquire_ms | median); mnew=$(jq_list "$m" db_new_connection_ms | median)
  mpre=$(jq_list "$m" partner_reused_ms | median); mpnew=$(jq_list "$m" partner_new_connection_ms | median)
  check "DNS: a resolver cache miss costs more than a hit (median $mdc > $mdw ms)" awk "BEGIN{exit !($mdc > $mdw)}"
  check "TLS handshake measured on every new connection (median $mtls ms > 0)" awk "BEGIN{exit !($mtls > 0)}"
  check "a reused connection opens no new connection ($newconns of $N)" equals "$newconns" 0
  check "DB: a new connection costs more than a pooled one (median $mnew > $macq ms)" awk "BEGIN{exit !($mnew > $macq)}"
  check "partner: a new connection costs more than a reused one (median $mpnew > $mpre ms)" awk "BEGIN{exit !($mpnew > $mpre)}"
  local ctls; ctls=$(diffcol 3 2 <<<"$pc" | median)
  local ctcp net; ctcp=$(diffcol 2 1 <<<"$pc" | median); net=$(awk -v a="$ctcp" -v b="$ctls" 'BEGIN{printf "%.1f", a+b}')
  echo "(Compare B and C: on the network the partner's TCP + TLS take about $net ms, yet a new Java"
  echo " connection costs about $mpnew ms. The rest is Java-side work: a new HttpClient sets up its own TLS context and"
  echo " threads. So a 'cold' partner call is mostly runtime cost here, not network cost.)"
  echo "(Each cost was measured on its own. Adding them up does not give the first-request time seen in M1: that"
  echo " also included the JVM warming up, which these measurements deliberately exclude.)"
}
jq_list() { docker run --rm -i "$TOOLS" jq -r ".$2[]" <<<"$1"; }
