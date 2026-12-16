# Changelog

Each part of the series is a git tag that matches its videos (see "Versions and updates" in the README). Changes after a tag are listed here.

## After part-1
- README: wording fix. "Each exercise breaks one part" was too broad: most exercises break one part on purpose; the others (about a dozen) show one mechanism at work. Every exercise checks its own evidence. Documentation only; no exercise changed.

## part-1: Part 1 Networking (December 2026)
First release, matching the Part 1 lessons (1.1–1.8) and the hands-on session.
- 18 containers: client, resolvers and DNS server, routers with nftables firewalls, NAT gateway, HAProxy load balancer (HTTP/1.1, 2 and 3), three Java 21 / Spring Boot app servers, PostgreSQL 16, mock payment partner, Jaeger, and a second region reached over BGP (FRR) and a WireGuard VPN.
- 44 exercises with automatic checks: DNS (7), TCP and TLS (8), firewall (4), NAT (3), load balancer (5), connections, pools, idempotency and tracing (7), BGP and VPN (4), the three incidents from lesson 1.8 (3), "what if" scenarios (3).
- `./lab verify`: 86 topology checks. Practical guide generated from a real clean-clone run.
  (The guide was generated at commit `9b4acb3`. The later commits before the tag changed only how images are built, what `./lab pay` prints, how `./lab doctor` builds its test image, and the secret-scanner configuration: no exercise's behaviour or output.)
- Windows guide (WSL 2 + Docker Desktop).
