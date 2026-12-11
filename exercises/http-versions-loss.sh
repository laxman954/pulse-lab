TITLE="HTTP/1.1 vs HTTP/2 vs HTTP/3 under packet loss: three transfer strategies compared"
SEGMENT="Connections (lesson 1.7)"
PROVES="how long the same page load (10 objects of 100 KB, fetched in parallel) takes with each tested transfer strategy (HTTP/1.1 over up to 6 connections; HTTP/2 over 1 connection; HTTP/3 over 1 QUIC connection) on our lab path, at 0 %, 2 % and 5 % packet loss with 20 ms delay each way, with the negotiated protocol verified on every transfer"
CANNOT="an isolated protocol benchmark: HTTP/1.1 used six connections and the others one, so this compares transfer strategies, not protocols alone; nor which is faster on the real internet: results depend on the path, loss pattern, congestion control, the implementations (here curl 8.14 and HAProxy 3.2) and the page itself; this is one controlled lab path"
LOSSES="0 2 5"; REPEATS=5; OBJECTS=10; KB=100
netem() { # netem LOSS% : 20 ms each way + loss on both directions of the internet router
  for i in users0 wan0; do docker exec pulse-inet-router tc qdisc replace dev $i root netem delay 20ms loss "$1%" limit 10000; done; }
do_break() { netem 2; }
do_fix()   { for i in users0 wan0; do docker exec pulse-inet-router tc qdisc del dev $i root 2>/dev/null; done; true; }
fetch() { docker exec -i pulse-client bash -s -- "$1" "$OBJECTS" "$KB" < "$LAB/exercises/_pageload.sh"; }   # -> "ms protocols connections"
do_run() {
  say "Setup: $OBJECTS objects x $KB KB, fetched in parallel by curl (HTTP/1.1: up to 6 connections, as browsers do; HTTP/2 and HTTP/3: one multiplexed connection). $REPEATS repeats per cell."
  cmd "tc qdisc replace dev users0 root netem delay 20ms loss <L>%     # on the internet router, both directions"
  cmd "curl --http1.1 | --http2 | --http3-only --parallel -w '%{http_version} %{num_connects}' <10 URLs>"
  local table="" ok_proto=1
  for L in $LOSSES; do
    netem "$L"; sleep 1
    for P in "--http1.1:1.1" "--http2:2" "--http3-only:3"; do
      local flag=${P%%:*} want=${P#*:} times="" seen conns
      for r in $(seq 1 $REPEATS); do
        local out; out=$(fetch "$flag"); times="$times$(cut -d' ' -f1 <<<"$out")\n"
        seen=$(cut -d' ' -f2 <<<"$out"); conns=$(cut -d' ' -f3 <<<"$out")
        [ "$seen" = "$want" ] || { ok_proto=0; echo "  protocol mismatch: wanted $want, saw $seen"; }
      done
      local st; st=$(printf "$times" | grep -v '^$' | stats)
      printf '  loss %s%%  HTTP/%-4s %s   connections per load: %s\n' "$L" "$want" "$st" "$conns"
      table="$table$L $want $(printf "$times" | grep -v '^$' | median)\n"
    done
  done
  do_fix
  RESULTS=$(printf "$table")
  check "every transfer used the protocol we asked for (verified per transfer)" equals "$ok_proto" 1
  for v in 1.1 2 3; do
    local a b; a=$(awk -v v=$v '$1==0 && $2==v {print $3}' <<<"$RESULTS"); b=$(awk -v v=$v '$1==5 && $2==v {print $3}' <<<"$RESULTS")
    check "HTTP/$v: 5 % loss is slower than no loss (median $b vs $a ms)" awk "BEGIN{exit !($b > $a)}"
  done
  echo "(No winner is asserted. This compares the tested transfer strategies (HTTP/1.1 over 6 connections, HTTP/2 and"
  echo " HTTP/3 over 1), not the protocols in isolation, on this one lab path. Read it with what it cannot prove.)"
}
