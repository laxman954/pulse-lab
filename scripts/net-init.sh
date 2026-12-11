#!/bin/sh
# Container start-up for every lab component (mounted read-only at /lab/net-init).
# 1. Set this container's routes (LAB_ROUTES, ';'-separated), replacing Docker's defaults.
# 2. Optionally load this host's own firewall rules (LAB_NFT), e.g. the LB's edge rules.
# 3. Drop NET_ADMIN before starting the real service, so the service cannot change routes or rules.
#    Routers keep it (LAB_KEEP_NET_ADMIN=1): routing and filtering is their job.
#    LAB_RUN_AS=<user> also switches to that user.
set -eu
if [ -n "${LAB_ROUTES:-}" ]; then
  ip route del default 2>/dev/null || true
  echo "$LAB_ROUTES" | tr ';' '\n' | while read -r r; do
    [ -n "$r" ] && ip route replace $r
  done
fi
if [ -n "${LAB_NFT:-}" ]; then nft -f "$LAB_NFT"; fi
if [ "${LAB_KEEP_NET_ADMIN:-0}" = 1 ]; then exec "$@"; fi
if [ -n "${LAB_RUN_AS:-}" ]; then
  exec setpriv --bounding-set=-net_admin --reuid="$LAB_RUN_AS" --regid="$LAB_RUN_AS" --init-groups -- "$@"
fi
exec setpriv --bounding-set=-net_admin -- "$@"
