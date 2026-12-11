# Load balancer: HAProxy 3.2 (built with QUIC on OpenSSL 3.5) + tools to set its routes and edge rules.
FROM haproxy:3.2-alpine@sha256:eafff59d618230cbbfac285637a1d4e8320b44f36d5fafde41926e86b2bb126e
USER root
RUN apk add --no-cache iproute2 nftables setpriv socat
