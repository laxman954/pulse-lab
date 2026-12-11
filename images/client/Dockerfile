# The user's machine (and the tools image used by `lab verify` probes).
# Debian trixie: curl is built with HTTP/3 (nghttp3, OpenSSL 3.5 QUIC).
FROM debian:trixie-slim
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      curl ca-certificates bind9-dnsutils openssl netcat-openbsd mtr-tiny traceroute \
      tcpdump tshark iproute2 iputils-ping jq bash util-linux procps \
    && rm -rf /var/lib/apt/lists/*
COPY client-start.sh /usr/local/bin/client-start
