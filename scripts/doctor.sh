#!/usr/bin/env bash
# lab doctor: is this machine able to run the lab? Checks Docker and the kernel features the exercises use,
# from inside an unprivileged container with only NET_ADMIN (exactly how the lab's routers run).
set -uo pipefail
echo "== Docker"
docker version --format '   engine {{.Server.Version}} ({{.Server.Os}}/{{.Server.Arch}})' || { echo "   Docker is not reachable"; exit 1; }
docker compose version | sed 's/^/   /'
docker info --format '   kernel {{.KernelVersion}}, {{.NCPU}} CPUs, {{.MemTotal}} bytes RAM'
echo "== Kernel features (tested in a container with NET_ADMIN only)"
if ! docker image inspect pulse-lab/router:part-1 >/dev/null 2>&1; then   # first run on a new machine: build the small test image
  echo "   (building the router image used for the test, once)"
  # plain docker build: works before the first ./lab up (no .env needed, unlike docker compose)
  docker build -q -t pulse-lab/router:part-1 "$(dirname "$0")/../images/netbase" >/dev/null || { echo "   could not build the test image"; exit 1; }
fi
docker run --rm --cap-add NET_ADMIN --entrypoint sh pulse-lab/router:part-1 -c '
fail=0
r() { if eval "$2" >/dev/null 2>&1; then echo "   OK    $1"; else echo "   NO    $1"; fail=1; fi; }
r "nftables (firewall rules)"                 "nft add table inet t && nft add chain inet t c \"{ type filter hook input priority 0; }\""
r "conntrack (connection tracking table)"     "conntrack -L"
r "tc netem (delay / loss simulation)"        "tc qdisc add dev eth0 root netem delay 10ms"
r "WireGuard (kernel module)"                 "ip link add wg0 type wireguard"
if sysctl -w net.netfilter.nf_conntrack_max=1000 >/dev/null 2>&1; then
  echo "   OK    nf_conntrack_max settable per container"
else
  echo "   NOTE  nf_conntrack_max is host-wide (read-only in containers): the table-full exercise uses an nft ct count limit"
fi
exit $fail'
