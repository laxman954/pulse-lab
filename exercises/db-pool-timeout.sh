TITLE="Database failure 1: the application's own pool runs dry (HikariCP acquisition timeout)"
SEGMENT="Connections: pools (lessons 1.7, 1.8)"
PROVES="when all 10 of app1's pooled connections are busy (here: waiting on a held table lock), further requests wait for the pool and fail after its 3 s connection-timeout, inside the app, while PostgreSQL itself reports no error and still accepts connections"
CANNOT="why the connections are busy (a lock, a slow query, a leak, too much traffic): pg_stat_activity and the slow-query log tell you"
LOCK_SECONDS=12
do_break() { # hold an exclusive lock on the payments table in the background
  docker exec -d pulse-db psql -U postgres -d payments -c "BEGIN; LOCK TABLE payments IN ACCESS EXCLUSIVE MODE; SELECT pg_sleep($LOCK_SECONDS); COMMIT;"; sleep 1; }
do_fix() { docker exec pulse-db psql -U postgres -d payments -tAc "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE query LIKE '%LOCK TABLE payments%' AND pid <> pg_backend_pid()" >/dev/null; }
do_run() {
  local since; since=$(now_utc)
  say "1. Break: a session holds an exclusive lock on the payments table for $LOCK_SECONDS s"
  do_break
  say "2. Twelve payments arrive at app1 at once (straight from the LB's network; app1's pool has 10 connections)"
  local i; for i in $(seq 1 12); do pay_app 10.0.2.10 "pool-$i-$(date +%s%N)" > "$LAB/captures/pool-$i.txt" & done
  sleep 1.5
  cmd "curl http://10.0.2.10:8080/admin/pool     # HikariCP's own counters"
  local pool; pool=$(app_admin 10.0.2.10 /admin/pool); echo "$pool"
  cmd "SELECT state, wait_event_type, count(*) FROM pg_stat_activity WHERE usename='app' GROUP BY 1,2"
  docker exec pulse-db psql -U postgres -d payments -c "SELECT state, wait_event_type, count(*) FROM pg_stat_activity WHERE usename='app' AND client_addr='10.0.2.10' GROUP BY 1,2"
  wait
  local codes; codes=$(cat "$LAB"/captures/pool-*.txt | grep -oE 'status=[0-9]+ total=[0-9.]+')
  echo "results:"; sort <<<"$codes" | awk '{print "  " $0}'
  local applog pglog; applog=$(docker logs --since "$since" pulse-app1 2>&1 | grep -m1 -E "SQLTransientConnectionException|Connection is not available")
  pglog=$(docker logs --since "$since" pulse-db 2>&1 | grep -E "FATAL|ERROR" | grep -v "terminating connection due to administrator")
  echo "app1 log:   $applog"
  echo "PostgreSQL: ${pglog:-(no errors)}"
  check "HikariCP saw all 10 connections active and requests waiting" has '"active":10' "$pool"
  check "requests beyond the pool failed with 500 after about 3 s" has "status=500 total=3\." "$codes"
  check "the app log names the pool timeout (HikariCP, 3000 ms)" has "Connection is not available, request timed out after 30[0-9][0-9]ms" "$applog"
  check "PostgreSQL logged no error: the database itself was fine" test -z "$pglog"
  check "once the lock was released, the 10 waiting payments completed (201)" bash -c "[ \$(grep -c 'status=201' <<<\"\$0\") -eq 10 ]" "$codes"
  do_fix
}
