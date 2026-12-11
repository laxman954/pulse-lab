# The user's machine (and the tools image used by `lab verify` probes).
# Debian trixie: curl is built with HTTP/3 (nghttp3, OpenSSL 3.5 QUIC).
FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      curl ca-certificates bind9-dnsutils openssl netcat-openbsd mtr-tiny traceroute \
      tcpdump tshark iproute2 iputils-ping jq bash util-linux procps \
    && rm -rf /var/lib/apt/lists/*
COPY client-start.sh /usr/local/bin/client-start
