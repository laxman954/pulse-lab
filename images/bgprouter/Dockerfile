# BGP routers for the region A <-> region B link (M4): Linux routing + nftables + FRR (BGP) + WireGuard (VPN).
FROM alpine:3.22
RUN apk add --no-cache iproute2 iproute2-tc nftables conntrack-tools tcpdump setpriv wireguard-tools-wg iputils frr
COPY bgp-router.sh /usr/local/bin/bgp-router
