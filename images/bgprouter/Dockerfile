# BGP routers for the region A <-> region B link (M4): Linux routing + nftables + FRR (BGP) + WireGuard (VPN).
FROM alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f
RUN apk add --no-cache iproute2 iproute2-tc nftables conntrack-tools tcpdump setpriv wireguard-tools-wg iputils frr
COPY bgp-router.sh /usr/local/bin/bgp-router
