#!/bin/sh
# Start-up for a region router: bring up the WireGuard tunnel, then FRR (zebra + bgpd + staticd), then idle.
# env: WG_ADDR (this end, e.g. 10.255.0.1/30), WG_KEY (private key file), WG_PEER_PUB (peer's public key file),
#      WG_ENDPOINT (peer's public ip:port), WG_ALLOWED (peer's tunnel address + its region, comma-separated)
set -e
ip link add wg0 type wireguard
wg set wg0 listen-port 51820 private-key "$WG_KEY" \
   peer "$(cat "$WG_PEER_PUB")" endpoint "$WG_ENDPOINT" allowed-ips "$WG_ALLOWED" persistent-keepalive 5
ip addr add "$WG_ADDR" dev wg0
ip link set wg0 mtu 1420 up
cp /lab/frr/daemons /etc/frr/daemons
cp "/lab/frr/$(hostname).conf" /etc/frr/frr.conf
chown -R frr:frr /etc/frr
/usr/lib/frr/frrinit.sh start
exec sleep infinity
