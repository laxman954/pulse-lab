TITLE="Database failure 2: PostgreSQL refuses new connections (SQLSTATE 53300)"
SEGMENT="Connections: pools (lessons 1.7, 1.8; incident 2 in lesson 1.8)"
PROVES="when the database server has no free connection slots for ordinary roles, PostgreSQL itself refuses the new connection with SQLSTATE 53300 (logged in PostgreSQL's own log), and the app that needed a new connection fails"
CANNOT="which client is using up the slots: pg_stat_activity (grouped by user and client address) shows that, and pool sizes x servers vs max_connections explains it"
LIMIT=14   # with superuser_reserved_connections = 3 (default): 11 slots for ordinary roles such as 'app'
psql_su() { docker exec pulse-db psql -U postgres -d payments "$@"; }
do_break() {
  lb_api 'set server be_app/app2 state maint' >/dev/null; lb_api 'set server be_app/app3 state maint' >/dev/null
  docker stop pulse-app2 pulse-app3 >/dev/null
  psql_su -tAc "ALTER SYSTEM SET max_connections = $LIMIT" >/dev/null; docker restart pulse-db >/dev/null
  for _ in $(seq 1 30); do docker exec pulse-db pg_isready -q -U postgres && break; sleep 1; done
  pay_app 10.0.2.10 "warm-$(date +%s%N)" >/dev/null; sleep 3                     # app1's pool refills to 10
  docker exec -d pulse-db psql -U postgres -d payments -c "SELECT pg_sleep(120)"    # one more session takes the last ordinary slot
  sleep 2; }
do_fix() {
  psql_su -tAc "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE query LIKE 'SELECT pg_sleep(120)%'" >/dev/null 2>&1
  psql_su -tAc "ALTER SYSTEM RESET max_connections" >/dev/null; docker restart pulse-db >/dev/null
  for _ in $(seq 1 30); do docker exec pulse-db pg_isready -q -U postgres && break; sleep 1; done
  docker start pulse-app2 pulse-app3 >/dev/null; docker compose -f "$LAB/compose.yaml" up -d --wait app2 app3 >/dev/null 2>&1
  lb_api 'set server be_app/app2 state ready' >/dev/null; lb_api 'set server be_app/app3 state ready' >/dev/null; wait_serving; }
do_run() {
  say "1. Break: max_connections = $LIMIT (3 reserved for superusers, so 11 for 'app'); app1 holds 10, one more session holds the 11th"
  do_break
  cmd "SHOW max_connections; SELECT usename, client_addr, count(*) FROM pg_stat_activity GROUP BY 1,2"
  psql_su -tAc "SHOW max_connections"
  psql_su -c "SELECT usename, client_addr, count(*) FROM pg_stat_activity WHERE backend_type='client backend' GROUP BY 1,2 ORDER BY 1"
  say "2. app2 starts, and needs its first database connection"
  local since; since=$(now_utc)
  docker start pulse-app2 >/dev/null; docker compose -f "$LAB/compose.yaml" up -d --wait app2 >/dev/null 2>&1
  local p; p=$(pay_app 10.0.2.11 "max-$(date +%s%N)"); echo "$p" | tail -1
  sleep 1
  local applog pglog; applog=$(docker logs --since "$since" pulse-app2 2>&1 | grep -m2 -E "PSQLException|FATAL|53300|Failed to initialize pool|Connection is not available")
  pglog=$(docker logs --since "$since" pulse-db 2>&1 | grep -m1 "sqlstate=53300")
  echo "app2 log:"; echo "$applog" | sed 's/^/  /'
  echo "PostgreSQL log:"; echo "  $pglog"
  check "PostgreSQL itself refused the connection: SQLSTATE 53300 in its own log" has "sqlstate=53300 FATAL" "$pglog"
  check "the refusal reason: the remaining slots are reserved for superusers" has "reserved for roles with the SUPERUSER attribute|too many clients" "$pglog"
  check "app2's error carries PostgreSQL's message (not just a pool timeout)" has "remaining connection slots are reserved|too many clients" "$applog"
  check "the payment through app2 failed (500)" has "status=500" "$p"
  say "3. Fix: max_connections back to the default, database restarted, app2 and app3 back"
  do_fix; p=$(pay_from_client); echo "$p" | tail -1
  check "after the fix: payment 201" has "status=201" "$p"
}
