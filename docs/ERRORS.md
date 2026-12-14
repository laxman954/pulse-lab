# Error catalogue: what each message means, and what to do

Every message below is **real output from this lab**, copied exactly from the recorded runs in the [practical guide](PRACTICAL-GUIDE.md). Search this page for the text you see (Ctrl+F / ⌘F), then read what it proves, what it cannot tell you, and how to confirm the cause. Each entry links to an exercise that reproduces it, so you can watch the failure happen and be fixed, and to the video lesson that explains the idea.

Addresses and names are the lab's (`api.example.com`, `10.0.2.10`, …); timings and IDs differ from run to run.

**How to read the boxes** (as in the videos): 🟥 **red lines** (`-`) are the failure, 🟩 **green lines** (`+`) are the same check after the fix, grey lines are the commands and the lab's step notes. The `-` / `+` at the start only switches on GitHub's colours: it is not part of the message.

**Work top-down:** name (DNS) → reach (TCP) → TLS → HTTP → load balancer → app → database / partner. The first layer that fails is usually the one to fix.

## Index
| You see | Layer | Entry |
|---|---|---|
| `curl: (6) Could not resolve host` + dig `status: NXDOMAIN` | DNS | [Name does not exist](#nxdomain) |
| dig `status: SERVFAIL` | DNS | [Resolver could not get an answer](#servfail) |
| dig `;; no servers could be reached` | DNS | [Nobody answered the DNS query](#dns-timeout) |
| `curl: (28) Connection timed out` | reach | [Silence until a timeout](#timeout) |
| `curl: (7) … Could not connect to server` + `Connection refused` | reach | [Refused at once](#refused) |
| `Network is unreachable` | reach | [No route](#unreachable) |
| `curl: (56) Recv failure: Connection reset by peer` · Java `SocketException: Connection reset` | reach | [Connection reset](#reset) |
| `HTTP/1.1 header parser received no bytes` (Java) | reach / NAT | [Reset on a pooled connection after idle time](#nat-idle) |
| `curl: (60) SSL certificate problem: certificate has expired` · Java `CertificateExpiredException` | TLS | [Certificate expired](#expired) |
| `curl: (60) SSL certificate problem: unable to get local issuer certificate` · Java `PKIX path building failed` | TLS | [Incomplete certificate chain](#chain) |
| `curl: (60) SSL: no alternative certificate subject name matches target hostname` · Java `No subject alternative DNS name matching` | TLS | [Certificate for a different name](#name) |
| HAProxy `502` with flags `SH--` | load balancer | [502: the server closed before answering](#lb502) |
| HAProxy `503` with flags `SC--` | load balancer | [503: could not connect to a server](#lb503) |
| HAProxy `504` with flags `sH--` | load balancer | [504: the server took too long](#lb504) |
| HAProxy `Server … is DOWN, reason: Layer4 connection problem` | load balancer | [Health check took a server out](#health) |
| `HttpTimeoutException: request timed out` (Java) | app → partner | [The app's call to a partner timed out](#httptimeout) |
| `Connection is not available, request timed out after 3000ms` (HikariCP) | app | [The app's own pool is empty](#pool) |
| `SQLSTATE 53300` · `remaining connection slots are reserved` | database | [PostgreSQL refused a connection](#53300) |
| timeouts to one destination + NAT `insert_failed` rising | NAT | [NAT ran out of ports](#natports) |
| `Frag needed and DF set (mtu = 1420)` | VPN | [Packet too big for the tunnel](#mtu) |
| two charges after a retry | app design | [Duplicate payment after a retry](#duplicate) |
| a forged `X-Forwarded-For` reaches the app | app design | [Spoofed client address](#xff) |

---

## DNS · lesson [1.1 DNS Explained Step by Step](https://youtu.be/PS_ISztm6aY)

<a id="nxdomain"></a>
### Name does not exist: `NXDOMAIN`
```diff
  $ dig apii.example.com
- ;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 48030
  $ curl https://apii.example.com/health
- curl: (6) Could not resolve host: apii.example.com
```
- **Means:** the DNS system answered, and the answer is "no such name".
- **Cannot tell you:** whether the name was mistyped or the record was deleted: both look the same.
- **Confirm:** `dig NAME` and read `status:`. Check the spelling, then the zone's records.
- **Note:** curl's exit 6 is the same for NXDOMAIN, SERVFAIL and a DNS timeout; only `dig` tells them apart.
- **Try it:** `./lab ex dns-nxdomain` · [guide](PRACTICAL-GUIDE.md#dns-nxdomain)

<a id="servfail"></a>
### Resolver could not get an answer: `SERVFAIL`
```diff
  $ dig +tries=1 +timeout=20 api.example.com
- ;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 7161
  $ dig @203.0.113.53 api.example.com     # ask the authoritative server yourself
- ;; communications error to 203.0.113.53#53: timed out
- ;; no servers could be reached
  2. Fix: ns1 back; confirm
+ ;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 38234
```
- **Means:** the resolver is up and answered, but it could not reach the authoritative server (or got a broken answer).
- **Cannot tell you:** which of those it was.
- **Confirm:** ask the authoritative server directly (`dig @SERVER NAME`); read the resolver's own log.
- **Try it:** `./lab ex dns-servfail` · [guide](PRACTICAL-GUIDE.md#dns-servfail) · also `./lab ex whatif-dns-down`

<a id="dns-timeout"></a>
### Nobody answered the DNS query
```diff
  $ dig +tries=1 +timeout=3 api.example.com
- ;; communications error to 198.51.100.53#53: timed out
- ;; no servers could be reached
  $ curl https://api.example.com/health
- curl: (6) Could not resolve host: api.example.com   (after 10 s)
  2. Fix: resolver back; confirm
+ ;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 185
```
- **Means:** the resolver itself could not be reached: no answer of any kind came back (there is no `status:` line).
- **Cannot tell you:** why: resolver down, a firewall dropping port 53, or a wrong resolver address in `/etc/resolv.conf`.
- **Confirm:** `cat /etc/resolv.conf`; `dig @RESOLVER NAME`; check firewall rules for port 53.
- **Try it:** `./lab ex dns-timeout` · [guide](PRACTICAL-GUIDE.md#dns-timeout)

## Reach (TCP), firewalls and routing · lessons [1.3 Firewalls Explained](https://youtu.be/lqp8zHooOk4) and [1.6 BGP Explained](https://youtu.be/Mm7SIOLakDg)

<a id="timeout"></a>
### Silence until a timeout
```diff
  $ curl -v --connect-timeout 5 https://api.example.com/health
- curl: (28) Connection timed out after 5003 milliseconds
  5. Fix: remove the exercise rule
+ health: 200
```
- **Means:** something dropped the packets silently: no answer came back until the client gave up.
- **Cannot tell you:** which firewall or device dropped them, or why.
- **Confirm:** firewall rule counters (`nft list ruleset`), a packet capture on each hop. Other causes with the same symptom: a full connection-tracking table (`./lab ex fw-conntrack-full`) and NAT port exhaustion ([below](#natports)).
- **Try it:** `./lab ex fw-drop-reject` · [guide](PRACTICAL-GUIDE.md#fw-drop-reject)

<a id="refused"></a>
### Refused at once
```diff
- * connect to 203.0.113.50 port 443 from 198.51.100.20 port 57202 failed: Connection refused
- curl: (7) Failed to connect to api.example.com port 443 after 1 ms: Could not connect to server
  $ nft list chain inet lab forward    # on the internet router
  iifname "users0" ip daddr 203.0.113.50 tcp dport 443 counter packets 1 bytes 60 reject with tcp reset comment "exercise:fwdemo"
  5. Fix: remove the exercise rule
+ health: 200
```
- **Means:** something actively rejected the connection (a TCP reset in reply to the connection request): nothing listening on that port, or a firewall rule that rejects.
- **Cannot tell you:** whether it was the server or a firewall in front of it.
- **Confirm:** `curl -v` shows the "Connection refused" line; on the server, `ss -ltn` shows whether anything listens on the port; check reject rules.
- **Try it:** `./lab ex fw-drop-reject` · [guide](PRACTICAL-GUIDE.md#fw-drop-reject)

<a id="unreachable"></a>
### No route: `Network is unreachable`
```diff
  $ curl -v --connect-timeout 5 http://10.0.2.10:8080/health
- * connect to 10.0.2.10 port 8080 from 198.51.100.20 port 38588 failed: Network is unreachable
- curl: (7) Failed to connect to 10.0.2.10 port 8080 after 0 ms: Could not connect to server
```
- **Means:** a router has no route to that address and said so at once.
- **Cannot tell you:** why the route is missing: a private address used from outside, a routing mistake, or a route withdrawn by BGP.
- **Confirm:** `ip route get ADDRESS` on each hop; on BGP routers, the learned routes (`./lab ex bgp-withdraw` shows a route disappearing while every link stays up).
- **Try it:** `./lab ex fw-drop-reject`, `./lab ex bgp-withdraw` · [guide](PRACTICAL-GUIDE.md#bgp-withdraw)

<a id="reset"></a>
### Connection reset
```diff
  $ curl --cacert lab-root.crt -X POST https://api.partner.example/v1/charge     # from app1's network
- curl: (56) Recv failure: Connection reset by peer
  3. What the user sees when the app's partner call is reset
- status=500 total=0.031753s
- app log: Caused by: java.net.SocketException: Connection reset
  4. Fix: partner back to normal
+ status=201 total=0.018631s
```
- **Means:** the other side actively killed an open connection: a TCP RST arrived.
- **Cannot tell you:** why the other side reset it: crash, overload, a middlebox, an idle timeout.
- **Confirm:** a capture shows the RST and who sent it; then that side's logs.
- **Try it:** `./lab ex tcp-reset` · [guide](PRACTICAL-GUIDE.md#tcp-reset) · lesson [1.7](https://youtu.be/d0vqvSsoBvw)

<a id="nat-idle"></a>
### Reset on a pooled connection after idle time
```diff
  3. The next payment through app1 reuses its pooled connection
- java.io.IOException: HTTP/1.1 header parser received no bytes
- Caused by: java.net.SocketException: Connection reset
  NAT port before: 40055 · port the partner saw now: 40811
  4. Recovery: the next request opens a fresh connection
+ CHECK OK    after the reset: payment 201 on a new connection
```
- **Means (in this lab):** the NAT no longer had a mapping for an idle pooled connection, so the app's next packet left with a new outside port; the partner did not know it and answered with a reset.
- **Cannot tell you:** from the app's error alone, that the NAT caused it: "Connection reset" has many causes. The new port in a capture is the evidence.
- **Fix:** keep pooled connections' idle time below the NAT's idle timeout, or use TCP keepalive.
- **Try it:** `./lab ex nat-idle-reset` · [guide](PRACTICAL-GUIDE.md#nat-idle-reset) · lesson [1.4 NAT Explained](https://youtu.be/4tjPjQK_aw0)

## TLS and certificates · lesson [1.2 How TLS Really Works](https://youtu.be/pOND02Bvv7I)

<a id="expired"></a>
### Certificate expired
```diff
  $ curl https://api.example.com/health
- curl: (60) SSL certificate problem: certificate has expired
  $ jclient get https://api.example.com/health   # the Java mobile client
- javax.net.ssl.SSLHandshakeException: (certificate_expired) PKIX path validation failed: java.security.cert.CertPathValidatorException: validity check failed
  …
- caused by: java.security.cert.CertificateExpiredException: NotAfter: Tue Apr 01 00:00:00 UTC 2025
  $ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
- Verify return code: 10 (certificate has expired)
  Fix: the LB serves the correct certificate again
+ curl: 200 · jclient: OK HTTP_2 200 {"status":"ok","served_by":"app2"}
```
- **Means:** the certificate's validity period is over, or the client's clock is wrong.
- **Cannot tell you:** which of the two.
- **Confirm:** `openssl s_client -connect HOST:443 -servername HOST` and compare the certificate's `notAfter` with the client's clock (`date -u`).
- **Try it:** `./lab ex tls-expired` · [guide](PRACTICAL-GUIDE.md#tls-expired)

<a id="chain"></a>
### Incomplete certificate chain (missing intermediate)
```diff
  $ curl https://api.example.com/health
- curl: (60) SSL certificate problem: unable to get local issuer certificate
  $ jclient get https://api.example.com/health   # the Java mobile client
- javax.net.ssl.SSLHandshakeException: (certificate_unknown) PKIX path building failed: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target
  $ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
   0 s:CN=api.example.com
- Verify return code: 21 (unable to verify the first certificate)
  Fix: the LB serves the correct certificate again
+ curl: 200 · jclient: OK HTTP_2 200 {"status":"ok","served_by":"app2"}
```
- **Means:** the client could not build a path from the server's certificate to a root it trusts.
- **Cannot tell you:** by itself, whether the root, the intermediate or the server's configuration is at fault.
- **Confirm:** `openssl s_client -connect HOST:443 -servername HOST -showcerts` shows what the server actually sent. The most common cause is a server that sends only its own certificate, not the intermediate. Some browsers hide this by fetching or caching the intermediate; apps and `curl` don't.
- **Try it:** `./lab ex tls-missing-intermediate`, `./lab ex incident-1-missing-intermediate` · [guide](PRACTICAL-GUIDE.md#tls-missing-intermediate)

<a id="name"></a>
### Certificate for a different name
```diff
  $ curl https://api.example.com/health
- curl: (60) SSL: no alternative certificate subject name matches target hostname 'api.example.com'
  $ jclient get https://api.example.com/health   # the Java mobile client
- javax.net.ssl.SSLHandshakeException: (certificate_unknown) No subject alternative DNS name matching api.example.com found.
  $ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
-  0 s:CN=www.example.com
  Verify return code: 0 (ok)
  Fix: the LB serves the correct certificate again
+ curl: 200 · jclient: OK HTTP_2 200 {"status":"ok","served_by":"app2"}
```
- **Means:** the certificate chain is valid, but not for the name the client asked for.
- **Cannot tell you:** whether DNS sent you to the wrong server, or the right server has the wrong certificate.
- **Confirm:** check what the name resolves to (`dig`), then the certificate's names (`openssl s_client … | openssl x509 -noout -ext subjectAltName`).
- **Try it:** `./lab ex tls-wrong-name` · [guide](PRACTICAL-GUIDE.md#tls-wrong-name)

## Load balancer (HAProxy) · lesson [1.5 Load Balancers Explained](https://youtu.be/bcoSLJOs86A)
HAProxy's log line ends with four **termination flags**: the first says who ended the session (`S` server, `s` server-side timeout, `C` client), the second at which stage (`H` waiting for response headers, `C` connecting). They are the fastest way to tell 502, 503 and 504 apart.

<a id="lb502"></a>
### 502: the server closed before answering (`SH--`)
```diff
- user: status=502 total=0.981120s
- be_app/app2 1/0/0/-1/969 502 209 - - SH-- 1/1/0/0/0 0/0 {} "POST https://api.example.com/v1/payments HTTP/2.0"
  4. Fix: app2 starts, all servers back, partner normal
+ status=201 total=0.885071s
```
- **Means (with this lab's HAProxy 3.2 configuration):** the app server's connection closed before any response.
- **Cannot tell you:** why the server died (crash, out of memory, a deploy): its own logs tell you.
- **Try it:** `./lab ex lb-502`, `./lab ex whatif-app-killed` · [guide](PRACTICAL-GUIDE.md#lb-502)

<a id="lb503"></a>
### 503: could not connect to a server (`SC--`)
```diff
- user: status=503 total=7.733587s
- be_app/app2 0/0/-1/-1/7012 503 217 - - SC-- 1/1/0/0/3 0/0 {} "POST https://api.example.com/v1/payments HTTP/2.0"
  4. Fix: app2 starts, all servers back, partner normal
+ status=201 total=0.885071s
```
- **Means (in this lab):** the LB could not establish a connection to the server, even after its retries (the `3` at the end of `1/1/0/0/3` is the retry count).
- **Note:** whether the same failure shows as 502 or 503 depends on the LB, its version and its retry settings; check yours.
- **Try it:** `./lab ex lb-502` · [guide](PRACTICAL-GUIDE.md#lb-502)

<a id="lb504"></a>
### 504: the server took too long (`sH--`)
```diff
  $ curl -X POST https://api.example.com/v1/payments -H 'Idempotency-Key: ex504-1796982590' ...
- status=504 total=10.018500s
- be_app/app3 0/0/0/-1/10004 504 198 - - sH-- 1/1/0/0/0 0/0 {} "POST https://api.example.com/v1/payments HTTP/2.0"
  3. Meanwhile the app is still waiting for the partner. 6 s later, look at the database
  payment ex504-1796982590 in the database: APPROVED|t
  4. Fix: partner fast again, app timeout back to 5 s
+ status=201 total=0.567181s
```
- **Means:** the app took longer than the LB was willing to wait (here the LB waits 10 s, the app waits 30 s for its partner). The LB gave up with 504 **while the app carried on and completed the payment.**
- **Cannot tell you:** whether the work behind a 504 succeeded or failed. Check the system of record (here the database) before retrying.
- **Fix:** every layer's timeout shorter than the one in front of it; safe retries need an idempotency key ([below](#duplicate)).
- **Try it:** `./lab ex lb-504`, `./lab ex incident-3-partner-no-timeout` · [guide](PRACTICAL-GUIDE.md#lb-504)

<a id="health"></a>
### Health check took a server out
```diff
- [WARNING]  (167) : Server be_app/app2 is DOWN, reason: Layer4 connection problem, info: "Connection refused", check duration: 0ms.
  3. Fix: app2 starts again; the LB puts it back after 2 good checks
+ [WARNING]  (167) : Server be_app/app2 is UP, reason: Layer7 check passed, code: 200, check duration: 8ms.
```
- **Means:** the LB's health check could not connect to the server, so the LB stopped sending it traffic; it is put back when checks pass again.
- **Try it:** `./lab ex lb-health` · [guide](PRACTICAL-GUIDE.md#lb-health)

## App, connections and database · lessons [1.7](https://youtu.be/d0vqvSsoBvw) and [1.8](https://youtu.be/f6zuEEVH7X4)

<a id="httptimeout"></a>
### The app's call to a partner timed out
```diff
  SYMPTOM: payments spin for 10 seconds, then fail
  status=504 total=10.014850s
  FIX: give the partner call a short timeout (3 s), so the app fails fast
- status=500 total=3.482031s
- app log: HttpTimeoutException: request timed out
  CONFIRM: when the partner recovers, payments succeed (the timeout stays in place)
+ status=201 total=0.650885s
```
- **Means:** the Java HTTP client gave up waiting for the partner. If the call had **no** timeout, the user would instead see a 504 from the LB while the app thread keeps waiting.
- **Fix:** an explicit timeout on every outbound call, shorter than the LB's.
- **Try it:** `./lab ex incident-3-partner-no-timeout` · [guide](PRACTICAL-GUIDE.md#incident-3-partner-no-timeout)

<a id="pool"></a>
### The app's own pool is empty (HikariCP)
```diff
  $ curl http://10.0.2.10:8080/admin/pool     # HikariCP's own counters
- {"idle":0,"waiting":2,"served_by":"app1","total":10,"active":10}
- status=500 total=3.043171
- java.sql.SQLTransientConnectionException: app-pool - Connection is not available, request timed out after 3000ms (total=10, active=10, idle=0, waiting=0)
  PostgreSQL: (no errors)
+ CHECK OK    once the lock was released, the 10 waiting payments completed (201)
```
- **Means:** all of the app's pooled connections were busy, so new requests waited for the pool and failed after its connection timeout. **The database reported no error** and still accepted connections: the limit was inside the app.
- **Cannot tell you:** why the connections were busy: a lock, a slow query, a leak, too much traffic.
- **Confirm:** `pg_stat_activity` (what each connection is doing) and the slow-query log.
- **Try it:** `./lab ex db-pool-timeout` · [guide](PRACTICAL-GUIDE.md#db-pool-timeout)

<a id="53300"></a>
### PostgreSQL refused a connection: `SQLSTATE 53300`
```diff
- 2026-12-11 09:41:27.782 UTC [112] sqlstate=53300 FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
- org.postgresql.util.PSQLException: FATAL: remaining connection slots are reserved for roles with the SUPERUSER attribute
  3. Fix: max_connections back to the default, database restarted, app2 and app3 back
+ status=201 total=0.581244s
```
- **Means:** the database server had no free connection slots for ordinary users, so PostgreSQL itself refused the new connection (it appears in PostgreSQL's own log, unlike the [pool timeout](#pool)).
- **Cannot tell you:** which client used up the slots.
- **Confirm:** `pg_stat_activity` grouped by user and client address. Check the sum: pool size × number of app servers must stay below `max_connections`.
- **Try it:** `./lab ex db-max-connections`, `./lab ex incident-2-pool-limit` · [guide](PRACTICAL-GUIDE.md#db-max-connections)

## NAT and VPN · lessons [1.4 NAT Explained](https://youtu.be/4tjPjQK_aw0) and [1.6 BGP Explained](https://youtu.be/Mm7SIOLakDg)

<a id="natports"></a>
### NAT ran out of ports
```diff
  $ curl --connect-timeout 5 https://api.partner.example/health     # from app3's network
- curl: (28) Connection timed out after 5005 milliseconds   (exit 28 after 5 s)
  $ conntrack -S      # per-CPU counters: insert_failed / drop rise when no outside port is free
  cpu=0   	found=0 insert_failed=0 drop=0
- cpu=1   	found=0 insert_failed=5 drop=5
  6. Fix: release the 5 connections and restore the 1000-port range
+ new connection: 200
```
- **Means:** the NAT can only hold as many simultaneous connections to one destination (address + port) as it has outside ports; when all are in use, new connections get no answer, while existing ones keep working.
- **Cannot tell you:** from the client, that ports ran out: it only sees a timeout. The NAT's table and counters (`conntrack -S`: `insert_failed`) are the evidence.
- **Fix:** more outside addresses or ports, connection reuse (pools, keep-alive), fewer short-lived connections.
- **Try it:** `./lab ex nat-port-exhaustion` · [guide](PRACTICAL-GUIDE.md#nat-port-exhaustion)

<a id="mtu"></a>
### Packet too big for the tunnel
```diff
  4. The same 1400-byte don't-fragment ping, now through the tunnel
- From 10.0.1.20 icmp_seq=1 Frag needed and DF set (mtu = 1420)
- 1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
+ 1392 bytes (1392 + 28 = 1420): 1400 bytes from 10.1.1.10: icmp_seq=1 ttl=61 time=0.226 ms
```
- **Means:** a packet marked "don't fragment" was bigger than the tunnel's MTU (1420 bytes for this WireGuard tunnel), so the router dropped it and said so. In real systems this shows up as connections that open but then hang on larger transfers.
- **Fix:** a smaller MTU or MSS on the path, and don't block the ICMP messages that report it.
- **Try it:** `./lab ex vpn-tunnel` · [guide](PRACTICAL-GUIDE.md#vpn-tunnel)

## Retries and trust · lessons [1.7](https://youtu.be/d0vqvSsoBvw) and [1.8](https://youtu.be/f6zuEEVH7X4)

<a id="duplicate"></a>
### Duplicate payment after a retry
No error message at all, which is what makes it dangerous: after a [504](#lb504), a naive retry created a second payment.
```diff
  1. A naive client: it gets 504, and retries with a NEW key (same user, same amount)
- database: 2 approved payments · partner charges: 1 + 1
  2. A safe client: it gets 504, and retries with the SAME key
+ CHECK OK    retry while the first is still running: 409, status PENDING, nothing charged again
+ CHECK OK    retry after it finished: 200 with the original result (APPROVED, replayed)
+ CHECK OK    exactly one row and one partner charge for this key (1 row, 1 charge)
```
- **Fix:** retry only with the **same** `Idempotency-Key`: the server answers 409 while the first attempt is running, then replays its result.
- **Also:** retries at several layers multiply (3 × 3 = 9 calls per user action); use one retrying layer, bounded, with backoff and jitter (`./lab ex retry-storm`).
- **Try it:** `./lab ex idempotency-retry` · [guide](PRACTICAL-GUIDE.md#idempotency-retry)

<a id="xff"></a>
### Spoofed client address (`X-Forwarded-For`)
```diff
  $ curl -H 'X-Forwarded-For: 192.0.2.66' -X POST https://api.example.com/v1/payments ...
- app log: … from=10.0.1.5 xff=192.0.2.66 xff_all=[192.0.2.66 | 198.51.100.20] …
```
- **Means:** the LB adds the real client address as its own `X-Forwarded-For` line and keeps the client's forged line in front of it; code that reads the header the usual way gets the forged value.
- **Fix:** trust only the entry your own LB added (the last one), or have the LB replace the header.
- **Try it:** `./lab ex lb-xff` · [guide](PRACTICAL-GUIDE.md#lb-xff)

---
Something you saw isn't here? [Open an issue](https://github.com/laxman954/pulse-lab/issues/new/choose) with the exact message.
