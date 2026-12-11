# Load balancer: HAProxy 3.2 (built with QUIC on OpenSSL 3.5) + tools to set its routes and edge rules.
FROM haproxy:3.2-alpine
USER root
RUN apk add --no-cache iproute2 nftables setpriv socat
