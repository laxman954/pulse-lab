TITLE="Incident 2 (lesson 1.8): one payment in three fails: pools over the database's limit"
SEGMENT="The three incidents, end to end (lesson 1.8)"
PROVES="following the evidence from the LB down to the database finds the cause: one app server can't get any database connection because the other two pools already use every slot (3 servers x pool 10 > max_connections - reserved); shrinking the pools to fit fixes it"
CANNOT="the right pool size for production: it also depends on query time, concurrency and headroom for deploys (when old and new servers overlap)"
LIMIT=23   # 3 reserved for superusers, so 20 for the app role
psql_su() { docker exec pulse-db psql -U postgres -d payments "$@"; }
db_restart() { docker restart pulse-db >/dev/null; for _ in $(seq 1 30); do docker exec pulse-db pg_isready -q -U postgres && break; sleep 1; done; }
app_conns() { psql_su -tAc "SELECT client_addr, count(*) FROM pg_stat_activity WHERE usename='app' GROUP BY 1 ORDER BY 1" | tr '\n' ' '; }
nine() { for i in $(seq 1 9); do pay_from_client | tail -1 | cut -d' ' -f1; done | sort | uniq -c | tr '\n' ' '; }
do_break() {
  docker stop pulse-app3 >/dev/null
  psql_su -tAc "ALTER SYSTEM SET max_connections = $LIMIT" >/dev/null; db_restart
  pay_app 10.0.2.10 "w1-$(date +%s%N)" >/dev/null; pay_app 10.0.2.11 "w2-$(date +%s%N)" >/dev/null
  for _ in $(seq 1 20); do [ "$(psql_su -tAc "SELECT count(*) FROM pg_stat_activity WHERE usename='app'")" -ge 20 ] && break; sleep 1; done
  docker compose -f "$LAB/compose.yaml" up -d --wait app3 >/dev/null 2>&1; wait_lb_up; sleep 2; }
do_fix() { psql_su -tAc "ALTER SYSTEM RESET max_connections" >/dev/null; db_restart; recreate_apps; }
do_run() {
  local since; since=$(now_utc)
  do_break
  say "SYMPTOM: support reports that some payments fail, about one in three"
  local s; s=$(nine); echo "9 payments: $s"
  say "EVIDENCE, top-down"
  echo "1-3. Name, TCP, TLS: fine (the requests reach the LB and get an answer from an app)"
  local lb; lb=$(docker logs --since "$since" pulse-lb 2>&1 | grep 'POST .*/v1/payments' | tail -9 | awk '{print $4, $6}' | sort | uniq -c | tr '\n' ' ')
  echo "4. LB log, server and status for the 9 payments: $lb"
  local a3; a3=$(docker logs --since "$since" pulse-app3 2>&1 | grep -m1 -oE "PSQLException: FATAL: [^]]*"); echo "5. app3 log: $a3"
  local pg; pg=$(docker logs --since "$since" pulse-db 2>&1 | grep -m1 "sqlstate=53300" | cut -c1-140); echo "6. PostgreSQL log: $pg"
  local cn mx; cn=$(app_conns); mx=$(psql_su -tAc "SHOW max_connections"); echo "7. Connections per app server: ${cn}; max_connections = ${mx} (3 reserved for superusers)"
  say "DIAGNOSIS: 3 servers x pool 10 = 30 connections wanted, but only $((mx-3)) are available to the app role; app3 got none"
  check "symptom: 6 payments succeed, 3 fail" bash -c "grep -qE '(^| )6 status=201' <<<\"\$0\" && grep -qE '(^| )3 status=500' <<<\"\$0\"" "$s"
  check "the LB shows all 3 failures came from app3" bash -c "grep -qE '3 be_app/app3 500' <<<\"\$0\"" "$lb"
  check "app3's error is PostgreSQL refusing the connection" has "remaining connection slots are reserved|too many clients" "$a3"
  check "PostgreSQL logged SQLSTATE 53300" has "sqlstate=53300" "$pg"
  check "app1 and app2 hold 10 each; app3 none" bash -c "grep -q '10.0.2.10|10' <<<\"\$0\" && grep -q '10.0.2.11|10' <<<\"\$0\" && ! grep -q '10.0.2.12' <<<\"\$0\"" "$cn"
  say "FIX: size the pools to fit: 3 servers x 6 = 18 <= 20"
  POOL_SIZE=6 recreate_apps
  say "CONFIRM"
  s=$(nine); echo "9 payments: $s"; sleep 2; cn=$(app_conns); echo "connections per app server: $cn"
  check "confirm: all 9 payments succeed" has "9 status=201" "$s"
  check "confirm: every app server has its 6 connections" bash -c "[ \$(grep -oE '\|6' <<<\"\$0\" | wc -l) -eq 3 ]" "$cn"
  say "Cleanup: max_connections and pool size back to the defaults"; do_fix
}
