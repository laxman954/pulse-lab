# pulse-lab practical guide (Part 1: Networking)

_Generated from real runs of every exercise (2026-12-11, commit `917979d`). The outputs below are what the lab printed; your
addresses will match, but timings, ports and IDs will differ a little from run to run._

## How to use this guide
1. Start the lab: `./lab up`, then `./lab verify` (all checks should pass).
2. For each exercise, **predict first**: what do you expect to see? Then run it.
3. Two ways to run an exercise:
   - `./lab ex NAME` runs the whole thing: break → evidence (each step checked) → fix → confirm.
   - `./lab break NAME`, then investigate with your own commands (`./lab sh client`, `dig`, `curl -v`, `openssl s_client`, the logs), then `./lab fix NAME`.
4. Read **"Proves"** and **"Cannot prove"** for each exercise. Knowing what a command can't tell you is as important as what it can.

## The debugging ladder (top-down)
**Name** (DNS) → **reach** (TCP: timeout? refused? no route?) → **TLS** (certificate, chain, name, dates) → **HTTP** (status, headers) → **load balancer** (its log: which server, which timer) → **app** (its log, its pool) → **database / partner** (their logs).

## Failure signatures at a glance
| You see | It usually means | Exercise |
|---|---|---|
| curl exit 6, `dig` status NXDOMAIN | the name doesn't exist | `dns-nxdomain` |
| curl exit 6, `dig` status SERVFAIL | the resolver couldn't get an answer | `dns-servfail` |
| curl exit 6, `dig` "no servers could be reached" | the resolver itself didn't answer | `dns-timeout` |
| curl exit 28, after the full timeout | something dropped the packets silently | `fw-drop-reject` |
| curl exit 7, verbose line "Connection refused" | something actively rejected the connection | `fw-drop-reject` |
| curl exit 7, verbose line "Network is unreachable" | no route to that address | `fw-drop-reject`, `bgp-withdraw` |
| curl exit 56, "Connection reset by peer" | the other side killed the connection (RST) | `tcp-reset`, `nat-idle-reset` |
| curl exit 60 | the certificate couldn't be verified (chain, name or dates) | `tls-*` |
| HTTP 502 from the LB | the app's connection closed before a response | `lb-502` |
| HTTP 504 from the LB | the app took longer than the LB waits | `lb-504`, `incident-3-partner-no-timeout` |
| HikariCP "Connection is not available", no database error | the app's own pool is exhausted | `db-pool-timeout` |
| PostgreSQL SQLSTATE 53300 | the database refused a new connection | `db-max-connections`, `incident-2-pool-limit` |


## Contents
- **1. DNS** (Lesson 1.1): [`dns-ttl`](#dns-ttl), [`dns-nxdomain`](#dns-nxdomain), [`dns-servfail`](#dns-servfail), [`dns-timeout`](#dns-timeout), [`dns-stale`](#dns-stale), [`dns-split`](#dns-split), [`dns-jvm-cache`](#dns-jvm-cache)
- **2. TCP and TLS** (Lesson 1.2): [`tcp-handshake`](#tcp-handshake), [`tcp-reset`](#tcp-reset), [`tls-inspect`](#tls-inspect), [`tls-missing-intermediate`](#tls-missing-intermediate), [`tls-wrong-name`](#tls-wrong-name), [`tls-expired`](#tls-expired), [`tls-plain-http`](#tls-plain-http), [`tls-decrypt-keylog`](#tls-decrypt-keylog)
- **3. Firewalls** (Lesson 1.3): [`fw-drop-reject`](#fw-drop-reject), [`fw-icmp-ratelimit`](#fw-icmp-ratelimit), [`fw-stateful`](#fw-stateful), [`fw-conntrack-full`](#fw-conntrack-full)
- **4. NAT** (Lesson 1.4): [`nat-two-sides`](#nat-two-sides), [`nat-idle-reset`](#nat-idle-reset), [`nat-port-exhaustion`](#nat-port-exhaustion)
- **5. Load balancer** (Lesson 1.5): [`lb-roundrobin`](#lb-roundrobin), [`lb-health`](#lb-health), [`lb-502`](#lb-502), [`lb-504`](#lb-504), [`lb-xff`](#lb-xff)
- **6. Connections, pools, retries and tracing** (Lessons 1.7 and 1.8): [`conn-cold-warm`](#conn-cold-warm), [`http-versions-loss`](#http-versions-loss), [`retry-storm`](#retry-storm), [`db-pool-timeout`](#db-pool-timeout), [`db-max-connections`](#db-max-connections), [`idempotency-retry`](#idempotency-retry), [`trace-request`](#trace-request)
- **7. BGP, peering and VPN** (Lesson 1.6): [`bgp-paths`](#bgp-paths), [`bgp-failover`](#bgp-failover), [`bgp-withdraw`](#bgp-withdraw), [`vpn-tunnel`](#vpn-tunnel)
- **8. The three incidents, end to end** (Lesson 1.8): [`incident-1-missing-intermediate`](#incident-1-missing-intermediate), [`incident-2-pool-limit`](#incident-2-pool-limit), [`incident-3-partner-no-timeout`](#incident-3-partner-no-timeout)
- **9. What if…?** (All of Part 1): [`whatif-nat-down`](#whatif-nat-down), [`whatif-app-killed`](#whatif-app-killed), [`whatif-dns-down`](#whatif-dns-down)

## 1. DNS
_Lesson 1.1_

<a id="dns-ttl"></a>
### `dns-ttl`: DNS: the resolver caches an answer and counts its TTL down

**Proves:** the user's resolver serves a cached answer and its remaining TTL falls; the authoritative server always gives the full 300 s

**Cannot prove:** how long the operating system or the application caches the answer on top (see dns-jvm-cache)

**Run it:** `./lab ex dns-ttl` · or `./lab break dns-ttl`, investigate, `./lab fix dns-ttl`

**Key commands:**

- `dig api.example.com            # asks the user's resolver 198.51.100.53`
- `dig @203.0.113.53 api.example.com`

**Checks (3 of 3 passed in the recorded run):**

- ✅ first answer from the resolver has the full TTL (300)
- ✅ 3 s later the resolver's TTL is lower (297 < 300)
- ✅ the authoritative server always says 300

<details><summary>Real output of the recorded run</summary>

```text
1. Empty the resolver's cache for this name, then ask twice, 3 s apart
$ dig api.example.com            # asks the user's resolver 198.51.100.53
api.example.com.	300	IN	A	203.0.113.50
api.example.com.	297	IN	A	203.0.113.50

2. Ask the authoritative server directly
$ dig @203.0.113.53 api.example.com
api.example.com.	300	IN	A	203.0.113.50
  CHECK OK    first answer from the resolver has the full TTL (300)
  CHECK OK    3 s later the resolver's TTL is lower (297 < 300)
  CHECK OK    the authoritative server always says 300
```
</details>

<a id="dns-nxdomain"></a>
### `dns-nxdomain`: DNS failure 1: NXDOMAIN, the name does not exist

**Proves:** the DNS system answered, and the answer is 'no such name' (status NXDOMAIN, with the zone's SOA as proof)

**Cannot prove:** whether you mistyped the name or the record was deleted: both look the same

**Run it:** `./lab ex dns-nxdomain` · or `./lab break dns-nxdomain`, investigate, `./lab fix dns-nxdomain`

**Key commands:**

- `dig apii.example.com`
- `curl https://apii.example.com/health`

**Checks (3 of 3 passed in the recorded run):**

- ✅ dig: status NXDOMAIN
- ✅ dig: the SOA of example.com comes back as proof
- ✅ curl: exit 6, could not resolve host

<details><summary>Real output of the recorded run</summary>

```text
1. Ask for a name that doesn't exist
$ dig apii.example.com
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 15017
example.com.		43	IN	SOA	ns1.example.com. hostmaster.example.com. 2026121101 3600 600 604800 60
;; SERVER: 198.51.100.53#53(198.51.100.53) (UDP)

2. What the application sees
$ curl https://apii.example.com/health
curl: (6) Could not resolve host: apii.example.com
  CHECK OK    dig: status NXDOMAIN
  CHECK OK    dig: the SOA of example.com comes back as proof
  CHECK OK    curl: exit 6, could not resolve host
```
</details>

<a id="dns-servfail"></a>
### `dns-servfail`: DNS failure 2: SERVFAIL, the resolver could not get an answer

**Proves:** the resolver is up and answered, but it could not reach the authoritative server (or got a broken answer)

**Cannot prove:** which of those it was: the resolver's own log, or asking the authoritative server directly, tells you

**Run it:** `./lab ex dns-servfail` · or `./lab break dns-servfail`, investigate, `./lab fix dns-servfail`

**Key commands:**

- `dig +tries=1 +timeout=20 api.example.com`
- `dig @203.0.113.53 api.example.com     # ask the authoritative server yourself`

**Checks (4 of 4 passed in the recorded run):**

- ✅ dig: status SERVFAIL (the resolver answered)
- ✅ asking ns1 directly: no answer at all
- ✅ curl: exit 6, could not resolve host
- ✅ after the fix: status NOERROR

<details><summary>Real output of the recorded run</summary>

```text
1. Break: the authoritative server (ns1, 203.0.113.53) goes down; the resolver's cache is empty
$ dig +tries=1 +timeout=20 api.example.com
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 2571
;; Query time: 1559 msec
;; SERVER: 198.51.100.53#53(198.51.100.53) (UDP)
(answered after 2 s: the resolver tried, gave up, and said so)
$ dig @203.0.113.53 api.example.com     # ask the authoritative server yourself
;; communications error to 203.0.113.53#53: timed out
;; no servers could be reached
  CHECK OK    dig: status SERVFAIL (the resolver answered)
  CHECK OK    asking ns1 directly: no answer at all
  CHECK OK    curl: exit 6, could not resolve host

2. Fix: ns1 back; confirm
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 14170
  CHECK OK    after the fix: status NOERROR
```
</details>

<a id="dns-timeout"></a>
### `dns-timeout`: DNS failure 3: timeout, nobody answered

**Proves:** the resolver itself could not be reached: no answer of any kind came back

**Cannot prove:** why: resolver down, a firewall dropping port 53, or a wrong resolver address in /etc/resolv.conf

**Run it:** `./lab ex dns-timeout` · or `./lab break dns-timeout`, investigate, `./lab fix dns-timeout`

**Key commands:**

- `dig +tries=1 +timeout=3 api.example.com`
- `curl https://api.example.com/health`

**Checks (4 of 4 passed in the recorded run):**

- ✅ dig: no status line at all, 'timed out' / 'no servers could be reached'
- ✅ dig: there is no status: line (nobody answered)
- ✅ curl: exit 6 (same exit code as NXDOMAIN and SERVFAIL; only dig tells them apart)
- ✅ after the fix: status NOERROR

<details><summary>Real output of the recorded run</summary>

```text
1. Break: the user's resolver (198.51.100.53) goes down
$ dig +tries=1 +timeout=3 api.example.com
;; communications error to 198.51.100.53#53: timed out
;; no servers could be reached
$ curl https://api.example.com/health
curl: (6) Could not resolve host: api.example.com   (after 10 s)
  CHECK OK    dig: no status line at all, 'timed out' / 'no servers could be reached'
  CHECK OK    dig: there is no status: line (nobody answered)
  CHECK OK    curl: exit 6 (same exit code as NXDOMAIN and SERVFAIL; only dig tells them apart)

2. Fix: resolver back; confirm
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 8020
  CHECK OK    after the fix: status NOERROR
```
</details>

<a id="dns-stale"></a>
### `dns-stale`: DNS: a changed record, and the stale answer until the TTL runs out

**Proves:** after a change, the authoritative server has the new answer at once, but a resolver keeps serving its cached old answer until the TTL expires

**Cannot prove:** how many other resolvers in the world still hold the old answer: each has its own cache and clock

**Run it:** `./lab ex dns-stale` · or `./lab break dns-stale`, investigate, `./lab fix dns-stale`

**Key commands:**

- `dig @203.0.113.53 api.example.com   # the authoritative server`
- `dig api.example.com                 # the user's resolver`

**Checks (5 of 5 passed in the recorded run):**

- ✅ authoritative server: the new address at once (203.0.113.51)
- ✅ resolver: still the old cached address (203.0.113.50)
- ✅ resolver: its TTL is still counting down (< 300)
- ✅ after expiry: the resolver fetches the new address
- ✅ after the fix: 203.0.113.50 again

<details><summary>Real output of the recorded run</summary>

```text
1. The resolver caches the current answer
api.example.com.	300	IN	A	203.0.113.50

2. Change: api.example.com now points to 203.0.113.51 (zone edited, ns1 reloaded)
$ dig @203.0.113.53 api.example.com   # the authoritative server
api.example.com.	300	IN	A	203.0.113.51
$ dig api.example.com                 # the user's resolver
api.example.com.	299	IN	A	203.0.113.50
  CHECK OK    authoritative server: the new address at once (203.0.113.51)
  CHECK OK    resolver: still the old cached address (203.0.113.50)
  CHECK OK    resolver: its TTL is still counting down (< 300)

3. When the cached answer expires (here: we flush it, instead of waiting up to 300 s)
api.example.com.	300	IN	A	203.0.113.51
  CHECK OK    after expiry: the resolver fetches the new address

4. Fix: the record goes back to 203.0.113.50
api.example.com.	300	IN	A	203.0.113.50
  CHECK OK    after the fix: 203.0.113.50 again
```
</details>

<a id="dns-split"></a>
### `dns-split`: DNS: split-horizon, the same name gives different answers inside and outside

**Proves:** the answer depends on which resolver you ask: outside users get the public address, our servers get the private one

**Cannot prove:** which answer a given machine will use: check its /etc/resolv.conf (and any VPN that changes it)

**Run it:** `./lab ex dns-split` · or `./lab break dns-split`, investigate, `./lab fix dns-split`

**Key commands:**

- `dig +short api.example.com`
- `dig +short api.example.com      # run inside app1's network`

**Checks (2 of 2 passed in the recorded run):**

- ✅ outside: the public address 203.0.113.50
- ✅ inside: the LB's private address 10.0.1.5

<details><summary>Real output of the recorded run</summary>

```text
1. From outside (the user's machine, resolver 198.51.100.53)
$ dig +short api.example.com
203.0.113.50

2. From inside (an app server's network, internal resolver 10.0.1.53)
$ dig +short api.example.com      # run inside app1's network
10.0.1.5
  CHECK OK    outside: the public address 203.0.113.50
  CHECK OK    inside: the LB's private address 10.0.1.5
```
</details>

<a id="dns-jvm-cache"></a>
### `dns-jvm-cache`: DNS (deeper): the JVM keeps its own DNS cache

**Proves:** a Java application can keep using an old address after the resolver already returns the new one, because the JVM caches lookups itself (about 30 s by default when no TTL is configured)

**Cannot prove:** the exact cache time in other Java setups: it depends on the java.security settings and the JDK version in use

**Run it:** `./lab ex dns-jvm-cache` · or `./lab break dns-jvm-cache`, investigate, `./lab fix dns-jvm-cache`

**Key commands:**

- `jclient resolve api.example.com 45`

**Checks (3 of 3 passed in the recorded run):**

- ✅ the operating system sees the new address right after the change
- ✅ the JVM keeps returning the old address after the change (24 more lookups)
- ✅ the JVM switches to the new address within the 45 s

<details><summary>Real output of the recorded run</summary>

```text
1. The Java client looks up api.example.com every second for 45 s; after 5 s the record changes
$ jclient resolve api.example.com 45
(record changed at 08:34:01 UTC; the operating system's lookup now says: 203.0.113.51)
networkaddress.cache.ttl (security property) = null
08:33:55  api.example.com -> 203.0.113.50
08:33:56  api.example.com -> 203.0.113.50
08:33:57  api.example.com -> 203.0.113.50
08:33:58  api.example.com -> 203.0.113.50
08:33:59  api.example.com -> 203.0.113.50
08:34  api.example.com -> 203.0.113.50
08:34:01  api.example.com -> 203.0.113.50
08:34:02  api.example.com -> 203.0.113.50
08:34:03  api.example.com -> 203.0.113.50
08:34:04  api.example.com -> 203.0.113.50
08:34:05  api.example.com -> 203.0.113.50
08:34:06  api.example.com -> 203.0.113.50
08:34:07  api.example.com -> 203.0.113.50
08:34:08  api.example.com -> 203.0.113.50
08:34:09  api.example.com -> 203.0.113.50
08:34:10  api.example.com -> 203.0.113.50
08:34:11  api.example.com -> 203.0.113.50
08:34:12  api.example.com -> 203.0.113.50
08:34:13  api.example.com -> 203.0.113.50
08:34:14  api.example.com -> 203.0.113.50
08:34:15  api.example.com -> 203.0.113.50
08:34:16  api.example.com -> 203.0.113.50
08:34:17  api.example.com -> 203.0.113.50
08:34:18  api.example.com -> 203.0.113.50
08:34:19  api.example.com -> 203.0.113.50
08:34:20  api.example.com -> 203.0.113.50
08:34:21  api.example.com -> 203.0.113.50
08:34:22  api.example.com -> 203.0.113.50
08:34:23  api.example.com -> 203.0.113.50
08:34:24  api.example.com -> 203.0.113.50
08:34:25  api.example.com -> 203.0.113.51
08:34:26  api.example.com -> 203.0.113.51
08:34:27  api.example.com -> 203.0.113.51
08:34:28  api.example.com -> 203.0.113.51
08:34:29  api.example.com -> 203.0.113.51
08:34:30  api.example.com -> 203.0.113.51
08:34:31  api.example.com -> 203.0.113.51
08:34:32  api.example.com -> 203.0.113.51
08:34:33  api.example.com -> 203.0.113.51
08:34:34  api.example.com -> 203.0.113.51
08:34:35  api.example.com -> 203.0.113.51
08:34:36  api.example.com -> 203.0.113.51
08:34:37  api.example.com -> 203.0.113.51
08:34:38  api.example.com -> 203.0.113.51
08:34:39  api.example.com -> 203.0.113.51
  CHECK OK    the operating system sees the new address right after the change
  CHECK OK    the JVM keeps returning the old address after the change (24 more lookups)
  CHECK OK    the JVM switches to the new address within the 45 s

2. Fix: record back
```
</details>


## 2. TCP and TLS
_Lesson 1.2_

<a id="tcp-handshake"></a>
### `tcp-handshake`: TCP and TLS: the handshake in a real capture, and the name that is not hidden

**Proves:** TCP's three-way handshake happens before TLS; the TLS ClientHello carries the server name (SNI) in clear, so an on-path observer sees which site you visit

**Cannot prove:** anything about the request itself (path, headers, body): after the handshake it is encrypted

**Run it:** `./lab ex tcp-handshake` · or `./lab break tcp-handshake`, investigate, `./lab fix tcp-handshake`

**Key commands:**

- `tcpdump -i users0 -w /captures/handshake.pcap 'host 203.0.113.50 and tcp port 443'   # then: curl https://api.example.com/health`
- `tshark -r handshake.pcap`

**Checks (4 of 4 passed in the recorded run):**

- ✅ frame 1 is the SYN from the client
- ✅ frame 2 is the SYN-ACK from the LB
- ✅ the ClientHello comes after the handshake
- ✅ SNI 'api.example.com' is readable in the capture

<details><summary>Real output of the recorded run</summary>

```text
1. Capture on the user's machine while it makes one HTTPS request
$ tcpdump -i users0 -w /captures/handshake.pcap 'host 203.0.113.50 and tcp port 443'   # then: curl https://api.example.com/health

2. Read it back (the same file opens in Wireshark: captures/handshake.pcap)
$ tshark -r handshake.pcap
1	198.51.100.20	203.0.113.50	··········S·	50214 → 443 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=2476027562 TSecr=0 WS=128
2	203.0.113.50	198.51.100.20	·······A··S·	443 → 50214 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=2570234737 TSecr=2476027562 WS=128
3	198.51.100.20	203.0.113.50	·······A····	50214 → 443 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=2476027562 TSecr=2570234737
4	198.51.100.20	203.0.113.50	·······AP···	Client Hello (SNI=api.example.com)
5	203.0.113.50	198.51.100.20	·······A····	443 → 50214 [ACK] Seq=1 Ack=1573 Win=68352 Len=0 TSval=2570234740 TSecr=2476027565
6	203.0.113.50	198.51.100.20	·······AP···	Server Hello, Change Cipher Spec, Application Data, Application Data, Application Data, Application Data
7	198.51.100.20	203.0.113.50	·······A····	50214 → 443 [ACK] Seq=1573 Ack=2475 Win=69248 Len=0 TSval=2476027566 TSecr=2570234741
8	198.51.100.20	203.0.113.50	·······AP···	Change Cipher Spec, Application Data
9	198.51.100.20	203.0.113.50	·······AP···	Application Data
10	203.0.113.50	198.51.100.20	·······AP···	Application Data
11	203.0.113.50	198.51.100.20	·······AP···	Application Data
12	198.51.100.20	203.0.113.50	·······A····	50214 → 443 [ACK] Seq=1760 Ack=3113 Win=75008 Len=0 TSval=2476027576 TSecr=2570234751
SNI in the ClientHello: api.example.com
  CHECK OK    frame 1 is the SYN from the client
  CHECK OK    frame 2 is the SYN-ACK from the LB
  CHECK OK    the ClientHello comes after the handshake
  CHECK OK    SNI 'api.example.com' is readable in the capture
```
</details>

<a id="tcp-reset"></a>
### `tcp-reset`: TCP: a real connection reset (RST)

**Proves:** the other side actively killed the connection: a TCP RST arrived, seen both as the error and in a capture

**Cannot prove:** why the other side reset it (crash, overload, a middlebox, an idle timeout): look at that side's logs

**Run it:** `./lab ex tcp-reset` · or `./lab break tcp-reset`, investigate, `./lab fix tcp-reset`

**Key commands:**

- `curl --cacert lab-root.crt -X POST https://api.partner.example/v1/charge     # from app1's network`

**Checks (5 of 5 passed in the recorded run):**

- ✅ curl: exit 56, 'Connection reset by peer'
- ✅ the capture shows a real RST from the partner (Flags [R])
- ✅ the payment fails with 500 (the app could not complete the partner call)
- ✅ the app log names the reset
- ✅ after the fix: payment 201

<details><summary>Real output of the recorded run</summary>

```text
1. Break: the partner now resets every charge request (it closes with SO_LINGER 0, so the kernel sends RST)

2. Call the partner from app1's network, capturing on the NAT's outside interface
$ curl --cacert lab-root.crt -X POST https://api.partner.example/v1/charge     # from app1's network
curl: (56) Recv failure: Connection reset by peer
capture on NAT wan0 (RST only):
08:43:26.889976 IP 203.0.113.200.443 > 203.0.113.10.40289: Flags [R.], seq 150263576, ack 1641710528, win 557, options [nop,nop,TS val 1776747427 ecr 2804701779], length 0
  CHECK OK    curl: exit 56, 'Connection reset by peer'
  CHECK OK    the capture shows a real RST from the partner (Flags [R])

3. What the user sees when the app's partner call is reset
{"timestamp":"2026-12-11T08:43:28.138+00:00","status":500,"error":"Internal Server Error","path":"/v1/payments"}
status=500 total=0.035570s
app log: Caused by: java.net.SocketException: Connection reset
  CHECK OK    the payment fails with 500 (the app could not complete the partner call)
  CHECK OK    the app log names the reset

4. Fix: partner back to normal
status=201 total=0.015825s
  CHECK OK    after the fix: payment 201
```
</details>

<a id="tls-inspect"></a>
### `tls-inspect`: TLS: inspect the certificate chain the LB sends

**Proves:** what the server actually sends: the server certificate, the intermediate, the TLS version, and the result of checking them against this client's trust store

**Cannot prove:** whether every client will trust it: each one checks against its own trust store (OS, browser, JVM)

**Run it:** `./lab ex tls-inspect` · or `./lab break tls-inspect`, investigate, `./lab fix tls-inspect`

**Key commands:**

- `openssl s_client -connect 203.0.113.50:443 -servername api.example.com`

**Checks (4 of 4 passed in the recorded run):**

- ✅ depth 0: the server certificate for api.example.com
- ✅ depth 1: the intermediate is sent too
- ✅ verified against the lab root: return code 0
- ✅ TLS 1.3

<details><summary>Real output of the recorded run</summary>

```text
1. Ask for the chain
$ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
 0 s:CN=api.example.com
 1 s:O=Pulse Lab (lab only), CN=Pulse Lab Intermediate CA
Verify return code: 0 (ok)
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
  CHECK OK    depth 0: the server certificate for api.example.com
  CHECK OK    depth 1: the intermediate is sent too
  CHECK OK    verified against the lab root: return code 0
  CHECK OK    TLS 1.3
```
</details>

<a id="tls-missing-intermediate"></a>
### `tls-missing-intermediate`: TLS failure: the server forgets to send the intermediate certificate

**Proves:** the client could not build a path from the server certificate to a root it trusts

**Cannot prove:** by itself, whether the root, the intermediate or the server's configuration is at fault: openssl s_client shows what was actually sent

**Run it:** `./lab ex tls-missing-intermediate` · or `./lab break tls-missing-intermediate`, investigate, `./lab fix tls-missing-intermediate`

**Key commands:**

- `curl https://api.example.com/health`
- `jclient get https://api.example.com/health   # the Java mobile client`
- `openssl s_client -connect 203.0.113.50:443 -servername api.example.com`

**Checks (5 of 5 passed in the recorded run):**

- ✅ curl: exit 60 'unable to get local issuer certificate'
- ✅ Java: javax.net.ssl.SSLHandshakeException at the top of the chain
- ✅ Java: the chain names 'SunCertPathBuilderException'
- ✅ after the fix: curl 200
- ✅ after the fix: Java client OK

<details><summary>Real output of the recorded run</summary>

```text
1. Break: the LB now serves lb-nochain.pem

2. curl (OpenSSL)
$ curl https://api.example.com/health
curl: (60) SSL certificate problem: unable to get local issuer certificate

3. The Java client (a real JVM)
$ jclient get https://api.example.com/health   # the Java mobile client
FAILED: exception chain (outermost first)
javax.net.ssl.SSLHandshakeException: (certificate_unknown) PKIX path building failed: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target
  caused by: javax.net.ssl.SSLHandshakeException: (certificate_unknown) PKIX path building failed: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target
    caused by: sun.security.validator.ValidatorException: PKIX path building failed: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target
      caused by: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target

4. What the server actually sent
$ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
 0 s:CN=api.example.com
Verification error: unable to verify the first certificate
Verify return code: 21 (unable to verify the first certificate)
  CHECK OK    curl: exit 60 'unable to get local issuer certificate'
  CHECK OK    Java: javax.net.ssl.SSLHandshakeException at the top of the chain
  CHECK OK    Java: the chain names 'SunCertPathBuilderException'

Fix: the LB serves the correct certificate again
curl: 200 · jclient: OK HTTP_2 200 {"served_by":"app2","status":"ok"}
  CHECK OK    after the fix: curl 200
  CHECK OK    after the fix: Java client OK
```
</details>

<a id="tls-wrong-name"></a>
### `tls-wrong-name`: TLS failure: the certificate is for a different name

**Proves:** the certificate chain is valid, but not for the name the client asked for

**Cannot prove:** whether DNS sent you to the wrong server, or the right server has the wrong certificate

**Run it:** `./lab ex tls-wrong-name` · or `./lab break tls-wrong-name`, investigate, `./lab fix tls-wrong-name`

**Key commands:**

- `curl https://api.example.com/health`
- `jclient get https://api.example.com/health   # the Java mobile client`
- `openssl s_client -connect 203.0.113.50:443 -servername api.example.com`

**Checks (5 of 5 passed in the recorded run):**

- ✅ curl: exit 60 'no alternative certificate subject name matches'
- ✅ Java: javax.net.ssl.SSLHandshakeException at the top of the chain
- ✅ Java: the chain names 'No subject alternative DNS name matching api.example.com'
- ✅ after the fix: curl 200
- ✅ after the fix: Java client OK

<details><summary>Real output of the recorded run</summary>

```text
1. Break: the LB now serves lb-wrongname.pem

2. curl (OpenSSL)
$ curl https://api.example.com/health
curl: (60) SSL: no alternative certificate subject name matches target hostname 'api.example.com'

3. The Java client (a real JVM)
$ jclient get https://api.example.com/health   # the Java mobile client
FAILED: exception chain (outermost first)
javax.net.ssl.SSLHandshakeException: (certificate_unknown) No subject alternative DNS name matching api.example.com found.
  caused by: javax.net.ssl.SSLHandshakeException: (certificate_unknown) No subject alternative DNS name matching api.example.com found.
    caused by: java.security.cert.CertificateException: No subject alternative DNS name matching api.example.com found.

4. What the server actually sent
$ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
 0 s:CN=www.example.com
 1 s:O=Pulse Lab (lab only), CN=Pulse Lab Intermediate CA
Verify return code: 0 (ok)
  CHECK OK    curl: exit 60 'no alternative certificate subject name matches'
  CHECK OK    Java: javax.net.ssl.SSLHandshakeException at the top of the chain
  CHECK OK    Java: the chain names 'No subject alternative DNS name matching api.example.com'

Fix: the LB serves the correct certificate again
curl: 200 · jclient: OK HTTP_2 200 {"served_by":"app2","status":"ok"}
  CHECK OK    after the fix: curl 200
  CHECK OK    after the fix: Java client OK
```
</details>

<a id="tls-expired"></a>
### `tls-expired`: TLS failure: the certificate has expired

**Proves:** the certificate's validity period is over, or the client's clock is wrong

**Cannot prove:** which of the two: compare the certificate's dates with the client's clock

**Run it:** `./lab ex tls-expired` · or `./lab break tls-expired`, investigate, `./lab fix tls-expired`

**Key commands:**

- `curl https://api.example.com/health`
- `jclient get https://api.example.com/health   # the Java mobile client`
- `openssl s_client -connect 203.0.113.50:443 -servername api.example.com`

**Checks (5 of 5 passed in the recorded run):**

- ✅ curl: exit 60 'certificate has expired'
- ✅ Java: javax.net.ssl.SSLHandshakeException at the top of the chain
- ✅ Java: the chain names 'CertificateExpiredException'
- ✅ after the fix: curl 200
- ✅ after the fix: Java client OK

<details><summary>Real output of the recorded run</summary>

```text
1. Break: the LB now serves lb-expired.pem

2. curl (OpenSSL)
$ curl https://api.example.com/health
curl: (60) SSL certificate problem: certificate has expired

3. The Java client (a real JVM)
$ jclient get https://api.example.com/health   # the Java mobile client
FAILED: exception chain (outermost first)
javax.net.ssl.SSLHandshakeException: (certificate_expired) PKIX path validation failed: java.security.cert.CertPathValidatorException: validity check failed
  caused by: javax.net.ssl.SSLHandshakeException: (certificate_expired) PKIX path validation failed: java.security.cert.CertPathValidatorException: validity check failed
    caused by: sun.security.validator.ValidatorException: PKIX path validation failed: java.security.cert.CertPathValidatorException: validity check failed
      caused by: java.security.cert.CertPathValidatorException: validity check failed
        caused by: java.security.cert.CertificateExpiredException: NotAfter: Tue Apr 01 00:00:00 UTC 2025

4. What the server actually sent
$ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
 0 s:CN=api.example.com
 1 s:O=Pulse Lab (lab only), CN=Pulse Lab Intermediate CA
Verification error: certificate has expired
Verify return code: 10 (certificate has expired)
  CHECK OK    curl: exit 60 'certificate has expired'
  CHECK OK    Java: javax.net.ssl.SSLHandshakeException at the top of the chain
  CHECK OK    Java: the chain names 'CertificateExpiredException'

Fix: the LB serves the correct certificate again
curl: 200 · jclient: OK HTTP_2 200 {"served_by":"app2","status":"ok"}
  CHECK OK    after the fix: curl 200
  CHECK OK    after the fix: Java client OK
```
</details>

<a id="tls-plain-http"></a>
### `tls-plain-http`: TLS: what an on-path observer reads over plain HTTP, and how a redirect and HSTS fix it

**Proves:** over plain HTTP anyone on the path reads the whole request, password included; over HTTPS they see only encrypted records; a redirect still leaks the first request; HSTS makes the client switch to HTTPS before sending anything

**Cannot prove:** that a first-ever visit is protected: HSTS only works once the browser has seen the header (or the site is on the browsers' preload list)

**Run it:** `./lab ex tls-plain-http` · or `./lab break tls-plain-http`, investigate, `./lab fix tls-plain-http`

**Key commands:**

- `curl -d 'user=demo&password=lab-only-secret' http://api.example.com/login`
- `curl --hsts /tmp/hsts.txt https://api.example.com/health     # LB sends: strict-transport-security: max-age=31536000`
- `curl -v --hsts /tmp/hsts.txt -d '...' http://api.example.com/login`

**Checks (7 of 7 passed in the recorded run):**

- ✅ over HTTP the observer reads the password
- ✅ over HTTPS the password does not appear
- ✅ the redirect works (301 to https)
- ✅ but the password still crossed the network once, in clear
- ✅ curl switched to HTTPS by itself because of HSTS
- ✅ nothing at all was sent to port 80
- ✅ port 80 is closed again (timeout)

<details><summary>Real output of the recorded run</summary>

```text
1. Break: a plain-HTTP login page on port 80. An observer on the path (the internet router) watches
$ curl -d 'user=demo&password=lab-only-secret' http://api.example.com/login
logged in (lab demo)
observer sees:
POST /login HTTP/1.1
POST /login HTTP/1.1
user=demo&password=lab-only-secret
  CHECK OK    over HTTP the observer reads the password

2. The same login over HTTPS
observer sees: 24 packets, encrypted; the password appears 0 times
  CHECK OK    over HTTPS the password does not appear

3. First fix: port 80 only redirects to HTTPS. But the first request was already sent in clear
HTTP 301 -> https://api.example.com/login
  CHECK OK    the redirect works (301 to https)
  CHECK OK    but the password still crossed the network once, in clear

4. Full fix: HSTS. After one HTTPS visit the client remembers 'HTTPS only' and never sends HTTP again
$ curl --hsts /tmp/hsts.txt https://api.example.com/health     # LB sends: strict-transport-security: max-age=31536000
strict-transport-security: max-age=31536000
$ curl -v --hsts /tmp/hsts.txt -d '...' http://api.example.com/login
* Switched from HTTP to HTTPS due to HSTS => https://api.example.com/login
* Connected to api.example.com (203.0.113.50) port 443
> POST /login HTTP/2
  CHECK OK    curl switched to HTTPS by itself because of HSTS
  CHECK OK    nothing at all was sent to port 80

5. Fix: port 80 closed again (the lab's normal state: HTTPS only)
  CHECK OK    port 80 is closed again (timeout)
```
</details>

<a id="tls-decrypt-keylog"></a>
### `tls-decrypt-keylog`: TLS (deeper, lab only): decrypting our own capture with the session keys

**Proves:** a TLS capture shows only encrypted records; the same capture becomes readable (method, path, body) when the client's own session secrets (SSLKEYLOGFILE) are available, which is how engineers debug their own HTTPS traffic

**Cannot prove:** anything about decrypting other people's traffic: without the session secrets the capture stays encrypted, and with TLS 1.3 even the server's private key wouldn't decrypt it (each session uses its own ephemeral keys)

**Run it:** `./lab ex tls-decrypt-keylog` · or `./lab break tls-decrypt-keylog`, investigate, `./lab fix tls-decrypt-keylog`

**Key commands:**

- `SSLKEYLOGFILE=/captures/sslkeys.log curl --http1.1 -X POST https://api.example.com/v1/payments ...`
- `tshark -r decrypt.pcap -Y http.request`
- `tshark -r decrypt.pcap -o tls.keylog_file:sslkeys.log -Y http.request -T fields -e http.request.method -e http.request.uri -e json.member -e json.value.number`

**Checks (4 of 4 passed in the recorded run):**

- ✅ curl recorded TLS 1.3 traffic secrets
- ✅ without the secrets: no HTTP request is readable
- ✅ with them: the method and path are readable
- ✅ with them: the request body is readable (amount_minor 4242)

<details><summary>Real output of the recorded run</summary>

```text
1. Capture one payment, while curl writes its TLS session secrets to a file
$ SSLKEYLOGFILE=/captures/sslkeys.log curl --http1.1 -X POST https://api.example.com/v1/payments ...
session secrets recorded: 4 lines

2. Without the secrets
$ tshark -r decrypt.pcap -Y http.request
HTTP requests visible: 0
    6   0.002736 203.0.113.50 → 198.51.100.20 TLSv1.3 2541 Server Hello, Change Cipher Spec, Application Data,
    8   0.010665 198.51.100.20 → 203.0.113.50 TLSv1.3 146 Change Cipher Spec, Application Data

3. With the secrets
$ tshark -r decrypt.pcap -o tls.keylog_file:sslkeys.log -Y http.request -T fields -e http.request.method -e http.request.uri -e json.member -e json.value.number
POST	/v1/payments	amount_minor,currency	4242
  CHECK OK    curl recorded TLS 1.3 traffic secrets
  CHECK OK    without the secrets: no HTTP request is readable
  CHECK OK    with them: the method and path are readable
  CHECK OK    with them: the request body is readable (amount_minor 4242)

Cleanup: delete the secrets and the capture (never kept, never committed)
```
</details>


## 3. Firewalls
_Lesson 1.3_

<a id="fw-drop-reject"></a>
### `fw-drop-reject`: Firewall: drop vs reject vs no route, three different errors

**Proves:** how the failure looks tells you what stopped you: drop = silence until a timeout; reject = an immediate 'refused'; no route = an immediate 'unreachable' from a router

**Cannot prove:** which firewall or router did it, or why: the rule counters (nft list ruleset) and a capture show that

**Run it:** `./lab ex fw-drop-reject` · or `./lab break fw-drop-reject`, investigate, `./lab fix fw-drop-reject`

**Key commands:**

- `curl -v --connect-timeout 5 https://api.example.com/health`
- `curl -v --connect-timeout 5 http://10.0.2.10:8080/health`
- `nft list chain inet lab forward    # on the internet router`

**Checks (5 of 5 passed in the recorded run):**

- ✅ drop: curl exit 28, a timeout (nothing came back)
- ✅ reject: curl exit 7; the verbose line says 'Connection refused'
- ✅ no route: curl exit 7; the verbose line says 'Network is unreachable'
- ✅ reject and no route share the same exit code and summary: only the verbose line differs
- ✅ after the fix: 200

<details><summary>Real output of the recorded run</summary>

```text
1. Break (drop): the internet router silently drops HTTPS to the LB
$ curl -v --connect-timeout 5 https://api.example.com/health
curl: (28) Connection timed out after 5003 milliseconds
   (exit 28, after 5.0 s)
  CHECK OK    drop: curl exit 28, a timeout (nothing came back)

2. Break (reject): the same rule, but it answers with a TCP reset
* connect to 203.0.113.50 port 443 from 198.51.100.20 port 54590 failed: Connection refused
curl: (7) Failed to connect to api.example.com port 443 after 1 ms: Could not connect to server
   (exit 7, after 0.0 s)
  CHECK OK    reject: curl exit 7; the verbose line says 'Connection refused'

3. No route: an address no router can reach (our private app server, from the internet)
$ curl -v --connect-timeout 5 http://10.0.2.10:8080/health
* connect to 10.0.2.10 port 8080 from 198.51.100.20 port 60766 failed: Network is unreachable
curl: (7) Failed to connect to 10.0.2.10 port 8080 after 0 ms: Could not connect to server
   (exit 7, after 0.0 s)
  CHECK OK    no route: curl exit 7; the verbose line says 'Network is unreachable'
  CHECK OK    reject and no route share the same exit code and summary: only the verbose line differs

4. The rule counters show who did it
$ nft list chain inet lab forward    # on the internet router
		iifname "users0" ip daddr 203.0.113.50 tcp dport 443 counter packets 1 bytes 60 reject with tcp reset comment "exercise:fwdemo"

5. Fix: remove the exercise rule
health: 200
  CHECK OK    after the fix: 200
```
</details>

<a id="fw-icmp-ratelimit"></a>
### `fw-icmp-ratelimit`: Firewall: the same blocked path gives two different errors (ICMP rate limiting)

**Proves:** a router reports 'network unreachable' with an ICMP message, but Linux limits how often it sends them (net.ipv4.icmp_ratelimit, 1000 ms by default), so fast repeated probes see some unreachables, then silent timeouts

**Cannot prove:** that a timeout always means a firewall drop: when error messages are rate-limited, a missing route can look like a drop too

**Run it:** `./lab ex fw-icmp-ratelimit` · or `./lab break fw-icmp-ratelimit`, investigate, `./lab fix fw-icmp-ratelimit`

**Key commands:**

- `for i in 1 2 3 4 5 6; do nc -vz -w 1 10.0.2.10 8080; done`

**Checks (3 of 3 passed in the recorded run):**

- ✅ fast probes: some 'unreachable' answers
- ✅ fast probes: then silent timeouts (the router stopped sending errors)
- ✅ spaced probes: every one gets 'unreachable'

<details><summary>Real output of the recorded run</summary>

```text
net.ipv4.icmp_ratelimit = 1000

1. Six probes to a private address, as fast as possible
$ for i in 1 2 3 4 5 6; do nc -vz -w 1 10.0.2.10 8080; done
08:35:36.456  nc: connect to 10.0.2.10 port 8080 (tcp) failed: Network is unreachable
08:35:36.458  nc: connect to 10.0.2.10 port 8080 (tcp) timed out: Operation now in progress
08:35:37.467  nc: connect to 10.0.2.10 port 8080 (tcp) timed out: Operation now in progress
08:35:38.479  nc: connect to 10.0.2.10 port 8080 (tcp) timed out: Operation now in progress
08:35:39.494  nc: connect to 10.0.2.10 port 8080 (tcp) timed out: Operation now in progress
08:35:40.502  nc: connect to 10.0.2.10 port 8080 (tcp) timed out: Operation now in progress

2. Four probes, 1.5 s apart
08:35:44.685  nc: connect to 10.0.2.10 port 8080 (tcp) failed: Network is unreachable
08:35:46.193  nc: connect to 10.0.2.10 port 8080 (tcp) failed: Network is unreachable
08:35:47.702  nc: connect to 10.0.2.10 port 8080 (tcp) failed: Network is unreachable
08:35:49.212  nc: connect to 10.0.2.10 port 8080 (tcp) failed: Network is unreachable
fast: 1 unreachable, 5 timeouts · spaced: 4 of 4 unreachable
  CHECK OK    fast probes: some 'unreachable' answers
  CHECK OK    fast probes: then silent timeouts (the router stopped sending errors)
  CHECK OK    spaced probes: every one gets 'unreachable'
```
</details>

<a id="fw-stateful"></a>
### `fw-stateful`: Firewall: stateful, replies get back in only because the firewall remembers the request

**Proves:** the core router allows replies only through connection tracking: remove the 'established' rule and the LB's connections to the apps fail, although the LB -> app rule is still there

**Cannot prove:** by itself which direction was blocked: the rule counters show requests matching 'LB -> app' while the replies land in the final drop rule

**Run it:** `./lab ex fw-stateful` · or `./lab break fw-stateful`, investigate, `./lab fix fw-stateful`

**Key commands:**

- `nft list chain inet lab forward`

**Checks (4 of 4 passed in the recorded run):**

- ✅ the user gets 503 (no app server is reachable)
- ✅ replies were dropped: the final drop counter rose (0 -> 23)
- ✅ the LB marked app servers DOWN (Layer4 timeout: no SYN-ACK came back)
- ✅ after the fix: 200

<details><summary>Real output of the recorded run</summary>

```text
1. Break: delete the core router's 'ct state established,related accept' rule
  		type filter hook forward priority filter; policy drop;
  		ct state invalid counter packets 0 bytes 0 drop
  		iifname "pub0" oifname "app0" ip saddr 10.0.1.5 ip daddr 10.0.2.0/24 tcp dport 8080 counter packets 1458 bytes 87480 accept comment "LB -> app :8080"
  		iifname "app0" oifname "data0" ip saddr 10.0.2.0/24 ip daddr 10.0.3.10 tcp dport 5432 counter packets 221 bytes 13260 accept comment "app -> database :5432"
  		iifname "app0" oifname "pub0" ip saddr 10.0.2.0/24 ip daddr 10.0.1.53 meta l4proto { tcp, udp } th dport 53 counter packets 97 bytes 6370 accept comment "app -> internal resolver :53"
  		iifname "app0" oifname "pub0" ip saddr 10.0.2.0/24 ip daddr != 10.0.0.0/8 tcp dport 443 counter packets 96 bytes 5760 accept comment "app -> internet :443 (via NAT)"
  		iifname "app0" oifname "pub0" ip saddr 10.0.2.0/24 ip daddr 10.1.0.0/16 tcp dport 8080 counter packets 90 bytes 5400 accept comment "app -> region B :8080 (via rtr-a)"
  		iifname "app0" oifname "pub0" ip saddr 10.0.2.0/24 ip daddr 10.1.0.0/16 icmp type echo-request counter packets 3 bytes 4276 accept comment "app -> region B ping"
  		counter packets 0 bytes 0 drop comment "everything else"

2. A request through the LB
status=503 total=0.008787s

3. Evidence on the core router: requests still match 'LB -> app'; the replies fall into the final drop
$ nft list chain inet lab forward
		iifname "pub0" oifname "app0" ip saddr 10.0.1.5 ip daddr 10.0.2.0/24 tcp dport 8080 counter packets 1470 bytes 88200 accept comment "LB -> app :8080"
		counter packets 23 bytes 1380 drop comment "everything else"
'everything else' drop counter: 0 before the break -> 23 now
LB: [WARNING]  (1039) : Server be_app/app2 is DOWN, reason: Layer4 timeout, check duration: 2003ms. 2 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
  CHECK OK    the user gets 503 (no app server is reachable)
  CHECK OK    replies were dropped: the final drop counter rose (0 -> 23)
  CHECK OK    the LB marked app servers DOWN (Layer4 timeout: no SYN-ACK came back)

4. Fix: reload the core router's rules
status=200
  CHECK OK    after the fix: 200
```
</details>

<a id="fw-conntrack-full"></a>
### `fw-conntrack-full`: Firewall (deeper): the connection table is full, new connections are dropped

**Proves:** when a stateful device can't track more connections, connections already in its table keep working but every new one is dropped silently (a timeout); its counters show the drops

**Cannot prove:** the exact real-world symptom: a real full table ('nf_conntrack: table full, dropping packet') can't be produced per container here, because the table size is VM-wide; this SIMULATES it with a limit of 5 tracked connections per client on the internet router

**Run it:** `./lab ex fw-conntrack-full` · or `./lab break fw-conntrack-full`, investigate, `./lab fix fw-conntrack-full`

**Checks (4 of 4 passed in the recorded run):**

- ✅ 5 connections are tracked
- ✅ the 6th new connection times out (exit 28)
- ✅ the router counted dropped packets
- ✅ after the fix: new connections work

<details><summary>Real output of the recorded run</summary>

```text
1. Break (simulated): the internet router tracks at most 5 connections to the LB from one client
(Limitation: a real nf_conntrack table is VM-wide and can't be shrunk per container; this rule SIMULATES a full table.)
		iifname "users0" ip daddr 203.0.113.50 tcp dport 443 ct state new add @ctfull_set { ip saddr ct count over 5 } counter packets 0 bytes 0 drop comment "exercise:ctfull"

2. Five long-lived connections fill it
tracked connections to the LB: 5

3. A sixth, new connection
curl: (28) Connection timed out after 4005 milliseconds (exit 28)
drop rule: packets 4
  CHECK OK    5 connections are tracked
  CHECK OK    the 6th new connection times out (exit 28)
  CHECK OK    the router counted dropped packets

4. Fix
new connection: 200
  CHECK OK    after the fix: new connections work
```
</details>


## 4. NAT
_Lesson 1.4_

<a id="nat-two-sides"></a>
### `nat-two-sides`: NAT: one connection, seen on both sides of the translation

**Proves:** the NAT rewrites the private source (10.0.2.10:port) to its public address and a port from its range (203.0.113.10:40000-40999), and remembers the pair in its table

**Cannot prove:** which app request a NAT port belongs to, once many share the NAT: match by time and conntrack entries, or log the source port in the app

**Run it:** `./lab ex nat-two-sides` · or `./lab break nat-two-sides`, investigate, `./lab fix nat-two-sides`

**Key commands:**

- `curl https://api.partner.example/health     # a new connection, from app1's network`
- `conntrack -L -p tcp --dport 443`

**Checks (4 of 4 passed in the recorded run):**

- ✅ inside (pub0): the SYN comes from 10.0.2.10
- ✅ outside (wan0): the same SYN leaves from 203.0.113.10, port 40000-40999
- ✅ the reply comes back to the NAT's address and is translated back (SYN-ACK on both sides)
- ✅ conntrack holds the pair: 10.0.2.10 <-> 203.0.113.10

<details><summary>Real output of the recorded run</summary>

```text
1. Capture new connections to the partner on both NAT interfaces (pub0 = inside, wan0 = outside)
$ curl https://api.partner.example/health     # a new connection, from app1's network
local port 41276 -> status 200
08:43:01.725111 pub0  In  IP 10.0.2.10.41276 > 203.0.113.200.443: Flags [S], seq 1797144153, win 64240, options [mss 1460,sackOK,TS val 2804676615 ecr 0,nop,wscale 7], length 0
08:43:01.725121 wan0  Out IP 203.0.113.10.40910 > 203.0.113.200.443: Flags [S], seq 1797144153, win 64240, options [mss 1460,sackOK,TS val 2804676615 ecr 0,nop,wscale 7], length 0
08:43:01.725136 wan0  In  IP 203.0.113.200.443 > 203.0.113.10.40910: Flags [S.], seq 766850717, ack 1797144154, win 65160, options [mss 1460,sackOK,TS val 1776722263 ecr 2804676615,nop,wscale 7], length 0
08:43:01.725138 pub0  Out IP 203.0.113.200.443 > 10.0.2.10.41276: Flags [S.], seq 766850717, ack 1797144154, win 65160, options [mss 1460,sackOK,TS val 1776722263 ecr 2804676615,nop,wscale 7], length 0

2. The NAT's table (conntrack)
$ conntrack -L -p tcp --dport 443
tcp      6 117 TIME_WAIT src=10.0.2.10 dst=203.0.113.200 sport=35616 dport=443 src=203.0.113.200 dst=203.0.113.10 sport=443 dport=40800 [ASSURED] mark=0 use=1
tcp      6 431987 ESTABLISHED src=10.0.2.10 dst=203.0.113.200 sport=57972 dport=443 src=203.0.113.200 dst=203.0.113.10 sport=443 dport=40810 [ASSURED] mark=0 use=1
  CHECK OK    inside (pub0): the SYN comes from 10.0.2.10
  CHECK OK    outside (wan0): the same SYN leaves from 203.0.113.10, port 40000-40999
  CHECK OK    the reply comes back to the NAT's address and is translated back (SYN-ACK on both sides)
  CHECK OK    conntrack holds the pair: 10.0.2.10 <-> 203.0.113.10
```
</details>

<a id="nat-idle-reset"></a>
### `nat-idle-reset`: NAT: the NAT forgets an idle connection, and the next request is reset

**Proves:** when the NAT no longer has a mapping for a connection (the key observable consequence of an expired idle timeout; simulated here), the app's next packet on its pooled connection leaves with a new NAT port; the partner doesn't know it and answers RST; the request fails

**Cannot prove:** from the app's error alone, that the NAT caused it: 'Connection reset' has many causes. The new port in the capture is the evidence

**Run it:** `./lab ex nat-idle-reset` · or `./lab break nat-idle-reset`, investigate, `./lab fix nat-idle-reset`

**Key commands:**

- `conntrack -D -p tcp --orig-src 10.0.2.10 --dport 443`

**Checks (6 of 6 passed in the recorded run):**

- ✅ the payment fails: 500
- ✅ the partner answers RST to a port it has never seen
- ✅ the RST is translated back to app1's pooled connection
- ✅ the NAT used a different outside port than before (40863 -> 40110)
- ✅ Java reports the reset
- ✅ after the reset: payment 201 on a new connection

<details><summary>Real output of the recorded run</summary>

```text
1. A payment through app1: its partner connection is now pooled (kept open)
(sent from the LB's network straight to app1, so we know which app server it uses)
{"id":"85a71fb9-5bbd-4c25-90a1-4e1781cb54e4","status":"APPROVED","partner_ref":"ptr_7ebc21e7f833","served_by":"app1"} status=201
tcp      6 431999 ESTABLISHED src=10.0.2.10 dst=203.0.113.200 sport=57964 dport=443 src=203.0.113.200 dst=203.0.113.10 sport=443 dport=40863 [ASSURED] mark=0 use=1

2. Break: the NAT forgets app1's connection
(SIMULATION of an expired mapping: we delete the NAT's conntrack entry, which reproduces the key observable
 consequence, that the NAT no longer knows the connection. It is not identical to a real timeout in every respect
 (no timer runs, nothing is logged by the NAT). Limitation: a real short per-connection idle timeout needs the
 nfnetlink_cttimeout kernel module, which a container can't load. Everything after this step is real behaviour.)
$ conntrack -D -p tcp --orig-src 10.0.2.10 --dport 443

3. The next payment through app1 reuses its pooled connection
{"timestamp":"2026-12-11T08:42:48.827+00:00","status":500,"error":"Internal Server Error","path":"/v1/payments"} status=500
08:42:48.813980 wan0  In  IP 203.0.113.200.443 > 203.0.113.10.40110: Flags [R], seq 1383469792, win 0, length 0
08:42:48.813983 pub0  Out IP 203.0.113.200.443 > 10.0.2.10.57964: Flags [R], seq 1383469792, win 0, length 0
java.io.IOException: HTTP/1.1 header parser received no bytes
Caused by: java.io.IOException: HTTP/1.1 header parser received no bytes
Caused by: java.net.SocketException: Connection reset
NAT port before: 40863 · port the partner saw now: 40110
  CHECK OK    the payment fails: 500
  CHECK OK    the partner answers RST to a port it has never seen
  CHECK OK    the RST is translated back to app1's pooled connection
  CHECK OK    the NAT used a different outside port than before (40863 -> 40110)
  CHECK OK    Java reports the reset

4. Recovery: the next request opens a fresh connection
{"id":"0bcf02ba-9715-4861-87d3-4652f0182710","status":"APPROVED","partner_ref":"ptr_bcfde0570d9e","served_by":"app1"} status=201
  CHECK OK    after the reset: payment 201 on a new connection
```
</details>

<a id="nat-port-exhaustion"></a>
### `nat-port-exhaustion`: NAT: port exhaustion, new connections fail while old ones keep working

**Proves:** the NAT can only have as many simultaneous connections to one destination (address + port) as it has outside ports; when they're all in use, new connections get no answer

**Cannot prove:** from the client, that ports ran out: it just sees a timeout. The NAT's table (and its counters) are the evidence

**Run it:** `./lab ex nat-port-exhaustion` · or `./lab break nat-port-exhaustion`, investigate, `./lab fix nat-port-exhaustion`

**Key commands:**

- `curl --connect-timeout 5 https://api.partner.example/health     # from app3's network`
- `conntrack -S      # per-CPU counters: insert_failed / drop rise when no outside port is free`

**Checks (5 of 5 passed in the recorded run):**

- ✅ all 5 outside ports are in use
- ✅ the 6th new connection gets no answer: curl exit 28 (timeout)
- ✅ app2, on its existing connection: payment still 201
- ✅ the NAT counted failed translations (insert_failed 0 -> 5)
- ✅ after the fix: new connections work (200)

<details><summary>Real output of the recorded run</summary>

```text
0. Before the break: one payment through app2, so app2 has a pooled (open) partner connection
{"id":"4cf9dcc9-595a-49a0-be42-15987f602882","status":"APPROVED","partner_ref":"ptr_ca2afd76392e","served_by":"app2"} status=201 total=0.541162s

1. Break: the NAT now has only 5 outside ports (40995-40999)
		oifname "wan0" ip saddr 10.0.0.0/16 meta l4proto { tcp, udp } counter packets 0 bytes 0 snat to 203.0.113.10:40995-40999 comment "source NAT, fixed port range (exercise: 5 ports)"

2. Five long-lived connections from app3's network to the partner use all five ports
NAT entries using the 5 ports: 5

3. A sixth, new connection
$ curl --connect-timeout 5 https://api.partner.example/health     # from app3's network
curl: (28) Connection timed out after 5006 milliseconds   (exit 28 after 5 s)

4. Payments during exhaustion (sent straight to one app server from the LB's network)
app2 reuses its pooled connection, which already has a NAT port:
{"id":"983d203e-013c-472a-bdb0-348cd9ea13f8","status":"APPROVED","partner_ref":"ptr_7aa96922d435","served_by":"app2"} status=201 total=0.006968s

5. The NAT's own evidence: connections it could not translate
$ conntrack -S      # per-CPU counters: insert_failed / drop rise when no outside port is free
cpu=0   	found=1 insert_failed=0 drop=0 
cpu=1   	found=1 insert_failed=0 drop=0 
cpu=2   	found=0 insert_failed=0 drop=0 
cpu=3   	found=0 insert_failed=5 drop=5 
  CHECK OK    all 5 outside ports are in use
  CHECK OK    the 6th new connection gets no answer: curl exit 28 (timeout)
  CHECK OK    app2, on its existing connection: payment still 201
  CHECK OK    the NAT counted failed translations (insert_failed 0 -> 5)

6. Fix: release the 5 connections and restore the 1000-port range
new connection: 200
  CHECK OK    after the fix: new connections work (200)
```
</details>


## 5. Load balancer
_Lesson 1.5_

<a id="lb-roundrobin"></a>
### `lb-roundrobin`: Load balancer: requests are spread across the three app servers

**Proves:** the LB sends successive requests to different healthy servers (round robin), and the app servers see the LB, not the user, as their client

**Cannot prove:** that the load is even under real traffic: with keep-alive and uneven request costs, per-server counts drift

**Run it:** `./lab ex lb-roundrobin` · or `./lab break lb-roundrobin`, investigate, `./lab fix lb-roundrobin`

**Key commands:**

- `for i in 1 2 3 4 5 6; do curl -s https://api.example.com/health; done`

**Checks (2 of 2 passed in the recorded run):**

- ✅ all three app servers answered
- ✅ no server took two requests in a row

<details><summary>Real output of the recorded run</summary>

```text
1. Six requests in a row
$ for i in 1 2 3 4 5 6; do curl -s https://api.example.com/health; done
{"served_by":"app3","status":"ok"}
{"served_by":"app1","status":"ok"}
{"served_by":"app2","status":"ok"}
{"served_by":"app3","status":"ok"}
{"served_by":"app1","status":"ok"}
{"served_by":"app2","status":"ok"}

2. The LB's log: which server took each one
198.51.100.20:41438 0/0/0/2/2
198.51.100.20:41450 0/0/0/2/2
198.51.100.20:41452 0/0/0/2/2
198.51.100.20:41464 0/0/0/2/2
198.51.100.20:41478 0/0/0/1/2
198.51.100.20:41480 0/0/0/2/2
  CHECK OK    all three app servers answered
  CHECK OK    no server took two requests in a row
```
</details>

<a id="lb-health"></a>
### `lb-health`: Load balancer: a failed server is taken out by health checks, and put back

**Proves:** the LB checks each server every 2 s; after 2 failures it stops sending traffic there, and after 2 successes it sends traffic again. Users keep getting answers from the other servers

**Cannot prove:** that the server is healthy for real requests: /health only proves the app answers, not that its database or partner calls work

**Run it:** `./lab ex lb-health` · or `./lab break lb-health`, investigate, `./lab fix lb-health`

**Checks (4 of 4 passed in the recorded run):**

- ✅ the LB marked app2 DOWN
- ✅ every request still answered 200
- ✅ app2 got none of them
- ✅ app2 serves traffic again

<details><summary>Real output of the recorded run</summary>

```text
1. All three servers UP
app1=UP app2=UP app3=UP 

2. Break: app2 stops
after 8 s: app1=UP app2=DOWN app3=UP 
Server be_app/app2 is DOWN, reason: Layer4 connection problem, info: "Connection refused", check duration: 0ms. 2 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
{"served_by":"app3","status":"ok"} 200
{"served_by":"app1","status":"ok"} 200
{"served_by":"app3","status":"ok"} 200
{"served_by":"app1","status":"ok"} 200
{"served_by":"app3","status":"ok"} 200
{"served_by":"app1","status":"ok"} 200
  CHECK OK    the LB marked app2 DOWN
  CHECK OK    every request still answered 200
  CHECK OK    app2 got none of them

3. Fix: app2 starts again; the LB puts it back after 2 good checks
app1=UP app2=UP app3=UP 
[WARNING]  (1185) : Server be_app/app2 is UP, reason: Layer7 check passed, code: 200, check duration: 2ms. 2 active and 0 backup servers online. 0 sessions requeued, 0 total in queue.
{"served_by":"app3","status":"ok"}
{"served_by":"app1","status":"ok"}
{"served_by":"app2","status":"ok"}
  CHECK OK    app2 serves traffic again
```
</details>

<a id="lb-502"></a>
### `lb-502`: Load balancer: the app server dies mid-request: 502, or 503 when the connection was reused

**Proves:** with OUR tested setup (HAProxy 3.2, this lab's haproxy.cfg: default retries = 3, no redispatch): when a server's connection closes before any response, the LB answers 502 (log flags 'SH'). If the LB had sent the request on a reused keep-alive connection, it can't tell this from the server simply closing an idle connection, so it retries; against a dead server that ends in 503 (flags 'SC', retries counted in the log)

**Cannot prove:** why the server died (crash, out of memory, a deploy): the server's own logs and the platform's events tell you

**Run it:** `./lab ex lb-502` · or `./lab break lb-502`, investigate, `./lab fix lb-502`

**Checks (5 of 5 passed in the recorded run):**

- ✅ A: the user gets 502 at once
- ✅ A: LB log: 502 from app2, flags SH (server aborted while the LB waited for the response)
- ✅ B: the user gets 503 after the LB's retries (several seconds)
- ✅ B: LB log: flags SC and 3 retries (it treated the dead reused connection like a connect failure)
- ✅ after the fix: payment 201

<details><summary>Real output of the recorded run</summary>

```text
1. Setup: only app2 takes traffic (app1, app3 drained with the LB's runtime API); the partner answers after 4 s

2. Case A: a fresh LB -> app2 connection (app2 has just restarted), app2 killed mid-request
(partner log: request ex502-fresh-1796978478 is in flight; killing app2 now)
user: status=502 total=0.507618s
LB log: 198.51.100.20:37296 [11/Dec/2026:08:41:18.087] fe_https~ be_app/app2 0/0/0/-1/499 502 209 - - SH-- 1/1/0/0/0 0/0 {} "POST https://api.example.com/v1/payments HTTP/2.0"
  CHECK OK    A: the user gets 502 at once
  CHECK OK    A: LB log: 502 from app2, flags SH (server aborted while the LB waited for the response)

3. Case B: the same crash, but the LB reuses a keep-alive connection to app2 (warmed by two requests)
(partner log: request ex502-reused-1796978487 is in flight; killing app2 now)
user: status=503 total=7.743429s
LB log: 198.51.100.20:60014 [11/Dec/2026:08:41:28.533] fe_https~ be_app/app2 0/0/-1/-1/7021 503 217 - - SC-- 1/1/0/0/3 0/0 {} "POST https://api.example.com/v1/payments HTTP/2.0"
  CHECK OK    B: the user gets 503 after the LB's retries (several seconds)
  CHECK OK    B: LB log: flags SC and 3 retries (it treated the dead reused connection like a connect failure)

4. Fix: app2 starts, all servers back, partner normal
status=201 total=0.511466s
  CHECK OK    after the fix: payment 201
(Same crash, two different errors in our tested HAProxy setup: what the user saw depended on whether the LB's
 connection was reused. Other load balancers, versions or retry settings can behave differently: check yours.)
```
</details>

<a id="lb-504"></a>
### `lb-504`: Load balancer: 504 Gateway Timeout, and the payment that went through anyway

**Proves:** the app waited longer than the LB was willing to (LB 'timeout server' 10 s < the app's 30 s partner timeout): the LB gave up with 504 while the app carried on and completed the payment

**Cannot prove:** whether the work behind a 504 succeeded or failed: check the system of record (here the database) before retrying

**Run it:** `./lab ex lb-504` · or `./lab break lb-504`, investigate, `./lab fix lb-504`

**Key commands:**

- `curl -X POST https://api.example.com/v1/payments -H 'Idempotency-Key: ex504-1796978519' ...`

**Checks (4 of 4 passed in the recorded run):**

- ✅ the user gets 504 after about 10 s
- ✅ the LB log shows 504 with termination flags sH (server timeout)
- ✅ the payment was approved anyway (APPROVED, with a partner reference)
- ✅ after the fix: payment 201

<details><summary>Real output of the recorded run</summary>

```text
1. Break: the partner takes 15 s; the app's partner timeout is raised to 30 s (the LB still waits only 10 s)

2. A payment
$ curl -X POST https://api.example.com/v1/payments -H 'Idempotency-Key: ex504-1796978519' ...
<html><body><h1>504 Gateway Time-out</h1>
The server didn't respond in time.
</body></html>

status=504 total=10.011004s
LB log: 198.51.100.20:39222 [11/Dec/2026:08:41:59.180] fe_https~ be_app/app1 0/0/0/-1/10002 504 198 - - sH-- 1/1/0/0/0 0/0 {} "POST https://api.example.com/v1/payments HTTP/2.0"

3. Meanwhile the app is still waiting for the partner. 6 s later, look at the database
payment ex504-1796978519 in the database: APPROVED|t
  CHECK OK    the user gets 504 after about 10 s
  CHECK OK    the LB log shows 504 with termination flags sH (server timeout)
  CHECK OK    the payment was approved anyway (APPROVED, with a partner reference)

4. Fix: partner fast again, app timeout back to 5 s
status=201 total=0.467203s
  CHECK OK    after the fix: payment 201
```
</details>

<a id="lb-xff"></a>
### `lb-xff`: Load balancer (deeper): a spoofed X-Forwarded-For header

**Proves:** the LB adds the real client address as its own X-Forwarded-For header line and keeps the client's forged line in front of it; code that reads the header the usual way (getHeader) gets the forged value

**Cannot prove:** the user's real address beyond our LB if other proxies sit in front: trust only the entry your own LB added (the last one), or have the LB replace the header

**Run it:** `./lab ex lb-xff` · or `./lab break lb-xff`, investigate, `./lab fix lb-xff`

**Key commands:**

- `curl -H 'X-Forwarded-For: 192.0.2.66' -X POST https://api.example.com/v1/payments ...`

**Checks (3 of 3 passed in the recorded run):**

- ✅ getHeader() returns the forged value (192.0.2.66)
- ✅ all header lines: the forged one first, then the real address our LB added
- ✅ the connection itself still comes from the LB (10.0.1.5)

<details><summary>Real output of the recorded run</summary>

```text
1. A payment with a forged header claiming to come from 192.0.2.66
$ curl -H 'X-Forwarded-For: 192.0.2.66' -X POST https://api.example.com/v1/payments ...
status=201
app log: 08:42:45.604 INFO  payment - pay id=22715f08-ad61-45d3-816e-cef8870f9ad2 key=xff-1796978565 from=10.0.1.5 xff=192.0.2.66 xff_all=[192.0.2.66 | 198.51.100.20] pool_acquire_ms=165.73 db_insert_ms=42.76 partner_dns_ms=0.57 partner_ms=242.24 partner_attempts=1 partner_status=200 db_update_ms=5.78 status=201
  CHECK OK    getHeader() returns the forged value (192.0.2.66)
  CHECK OK    all header lines: the forged one first, then the real address our LB added
  CHECK OK    the connection itself still comes from the LB (10.0.1.5)
```
</details>


## 6. Connections, pools, retries and tracing
_Lessons 1.7 and 1.8_

<a id="conn-cold-warm"></a>
### `conn-cold-warm`: Connections: cold vs warm, each cost measured on its own

**Proves:** how much each first-time cost adds, measured separately and repeated: a DNS lookup the resolver must fetch vs one it has cached; a new TCP connection; a TLS handshake; reusing a connection (no new TCP or TLS); borrowing a pooled database connection vs opening a new one; a partner call on a reused vs a new connection

**Cannot prove:** what a particular user will see: real costs depend on distance (here the 'internet' is a few metres of virtual cable), load and the JVM's warm-up, which these isolated measurements deliberately leave out

**Run it:** `./lab ex conn-cold-warm` · or `./lab break conn-cold-warm`, investigate, `./lab fix conn-cold-warm`

**Key commands:**

- `unbound-control flush api.example.com; curl -w '%{time_namelookup} ...' https://api.example.com/health   # x10`
- `curl https://api.example.com/health https://api.example.com/health   # two requests, one connection (x10)`
- `curl -X POST http://10.0.2.10:8080/admin/measure?n=10     # from inside the network; the LB refuses /admin`

**Checks (5 of 5 passed in the recorded run):**

- ✅ DNS: a resolver cache miss costs more than a hit (median 1.25 > 0.90 ms)
- ✅ TLS handshake measured on every new connection (median 7.81 ms > 0)
- ✅ a reused connection opens no new connection (0 of 10)
- ✅ DB: a new connection costs more than a pooled one (median 4.41 > 0.03 ms)
- ✅ partner: a new connection costs more than a reused one (median 45.43 > 1.05 ms)

<details><summary>Real output of the recorded run</summary>

```text
A. Client side: 10 repeats each (curl -w timings; the client has no DNS cache of its own, so every request asks the resolver)
$ unbound-control flush api.example.com; curl -w '%{time_namelookup} ...' https://api.example.com/health   # x10
$ curl https://api.example.com/health https://api.example.com/health   # two requests, one connection (x10)
  DNS, resolver must fetch (cache flushed)       median 1.25 ms (min 1.18, max 2.07, n=10)
  DNS, resolver has it cached                    median 0.90 ms (min 0.84, max 0.98, n=10)
  TCP connect (new connection)                   median 0.15 ms (min 0.15, max 0.16, n=10)
  TLS handshake (new connection)                 median 7.81 ms (min 7.74, max 8.05, n=10)
  whole request, new connection                  median 11.07 ms (min 10.85, max 11.44, n=10)
  whole request, reused connection               median 1.99 ms (min 1.78, max 2.89, n=10)
  new connections opened by the second request of each pair: 0 of 10

B. Inside app1, on a warm JVM (lab-only /admin/measure, 10 repeats each, after a warm-up round)
$ curl -X POST http://10.0.2.10:8080/admin/measure?n=10     # from inside the network; the LB refuses /admin
  DB: borrow a pooled connection (HikariCP)      median 0.03 ms (min 0.02, max 0.35, n=10)
  DB: open a new connection (TCP + auth)         median 4.41 ms (min 3.86, max 5.41, n=10)
  partner call, reused connection                median 1.05 ms (min 0.81, max 46.73, n=10)
  partner call, new connection (Java: new client + TCP + TLS) median 45.43 ms (min 44.41, max 47.58, n=10)

C. The partner connection from app1's network, broken down (curl -w, 10 repeats)
  DNS (internal resolver)                        median 0.65 ms (min 0.60, max 0.85, n=10)
  TCP connect, through core router + NAT         median 0.11 ms (min 0.10, max 0.12, n=10)
  TLS handshake with the partner                 median 2.78 ms (min 2.63, max 2.88, n=10)
  CHECK OK    DNS: a resolver cache miss costs more than a hit (median 1.25 > 0.90 ms)
  CHECK OK    TLS handshake measured on every new connection (median 7.81 ms > 0)
  CHECK OK    a reused connection opens no new connection (0 of 10)
  CHECK OK    DB: a new connection costs more than a pooled one (median 4.41 > 0.03 ms)
  CHECK OK    partner: a new connection costs more than a reused one (median 45.43 > 1.05 ms)
(Compare B and C: on the network the partner's TCP + TLS take about 2.9 ms, yet a new Java
 connection costs about 45.43 ms. The rest is Java-side work: a new HttpClient sets up its own TLS context and
 threads. So a 'cold' partner call is mostly runtime cost here, not network cost.)
(Each cost was measured on its own. Adding them up does not give the first-request time seen in M1: that
 also included the JVM warming up, which these measurements deliberately exclude.)
```
</details>

<a id="http-versions-loss"></a>
### `http-versions-loss`: HTTP/1.1 vs HTTP/2 vs HTTP/3 under packet loss: three transfer strategies compared

**Proves:** how long the same page load (10 objects of 100 KB, fetched in parallel) takes with each tested transfer strategy (HTTP/1.1 over up to 6 connections; HTTP/2 over 1 connection; HTTP/3 over 1 QUIC connection) on our lab path, at 0 %, 2 % and 5 % packet loss with 20 ms delay each way, with the negotiated protocol verified on every transfer

**Cannot prove:** an isolated protocol benchmark: HTTP/1.1 used six connections and the others one, so this compares transfer strategies, not protocols alone; nor which is faster on the real internet: results depend on the path, loss pattern, congestion control, the implementations (here curl 8.14 and HAProxy 3.2) and the page itself; this is one controlled lab path

**Run it:** `./lab ex http-versions-loss` · or `./lab break http-versions-loss`, investigate, `./lab fix http-versions-loss`

**Key commands:**

- `tc qdisc replace dev users0 root netem delay 20ms loss <L>%     # on the internet router, both directions`
- `curl --http1.1 | --http2 | --http3-only --parallel -w '%{http_version} %{num_connects}' <10 URLs>`

**Checks (4 of 4 passed in the recorded run):**

- ✅ every transfer used the protocol we asked for (verified per transfer)
- ✅ HTTP/1.1: 5 % loss is slower than no loss (median 1521.00 vs 366.00 ms)
- ✅ HTTP/2: 5 % loss is slower than no loss (median 5082.00 vs 663.00 ms)
- ✅ HTTP/3: 5 % loss is slower than no loss (median 5781.00 vs 461.00 ms)

<details><summary>Real output of the recorded run</summary>

```text
Setup: 10 objects x 100 KB, fetched in parallel by curl (HTTP/1.1: up to 6 connections, as browsers do; HTTP/2 and HTTP/3: one multiplexed connection). 5 repeats per cell.
$ tc qdisc replace dev users0 root netem delay 20ms loss <L>%     # on the internet router, both directions
$ curl --http1.1 | --http2 | --http3-only --parallel -w '%{http_version} %{num_connects}' <10 URLs>
  loss 0%  HTTP/1.1  median 366.00 ms (min 320.00, max 375.00, n=5)   connections per load: 6
  loss 0%  HTTP/2    median 663.00 ms (min 493.00, max 675.00, n=5)   connections per load: 1
  loss 0%  HTTP/3    median 461.00 ms (min 436.00, max 477.00, n=5)   connections per load: 1
  loss 2%  HTTP/1.1  median 634.00 ms (min 469.00, max 1415.00, n=5)   connections per load: 6
  loss 2%  HTTP/2    median 1967.00 ms (min 1027.00, max 2684.00, n=5)   connections per load: 1
  loss 2%  HTTP/3    median 1165.00 ms (min 511.00, max 3418.00, n=5)   connections per load: 1
  loss 5%  HTTP/1.1  median 1521.00 ms (min 1194.00, max 11648.00, n=5)   connections per load: 6
  loss 5%  HTTP/2    median 5082.00 ms (min 1724.00, max 5710.00, n=5)   connections per load: 1
  loss 5%  HTTP/3    median 5781.00 ms (min 5258.00, max 7019.00, n=5)   connections per load: 1
  CHECK OK    every transfer used the protocol we asked for (verified per transfer)
  CHECK OK    HTTP/1.1: 5 % loss is slower than no loss (median 1521.00 vs 366.00 ms)
  CHECK OK    HTTP/2: 5 % loss is slower than no loss (median 5082.00 vs 663.00 ms)
  CHECK OK    HTTP/3: 5 % loss is slower than no loss (median 5781.00 vs 461.00 ms)
(No winner is asserted. This compares the tested transfer strategies (HTTP/1.1 over 6 connections, HTTP/2 and
 HTTP/3 over 1), not the protocols in isolation, on this one lab path. Read it with what it cannot prove.)
```
</details>

<a id="retry-storm"></a>
### `retry-storm`: Retries: from a retry storm to bounded retries with backoff, jitter and one retrying layer

**Proves:** how many calls reach a failing partner for the same 20 user actions: retries at two layers multiply (3 x 3 = 9 calls per action); one bounded retrying layer gives 3; exponential backoff spaces the retries but leaves them in synchronised waves; jitter spreads them out

**Cannot prove:** the right numbers for a real system: retry counts, backoff and timeouts depend on the dependency's capacity and the user's patience; and retries only help with failures that are temporary

**Run it:** `./lab ex retry-storm` · or `./lab break retry-storm`, investigate, `./lab fix retry-storm`

**Checks (6 of 6 passed in the recorded run):**

- ✅ A: two layers multiply: 3 x 3 = 9 calls per user action (180 = 180)
- ✅ B: one bounded layer: 3 calls per user action (60 = 60)
- ✅ C and D: backoff and jitter don't change the count, only the timing (60, 60)
- ✅ C: without jitter every action waits almost the same time before retrying (spread 2.2 ms < 12 ms)
- ✅ D: jitter spreads the waits widely (spread 30.1 ms > 20 ms, and more than twice C's 2.2 ms)
- ✅ after the fix: payment 201

<details><summary>Real output of the recorded run</summary>

```text
Break: the partner fails every charge (500). 20 users pay at the same moment.

A. Retry storm: the client retries (3 attempts, a new key each time) AND each app server retries the partner (3 attempts), no waiting
  A. two retrying layers, no backoff                         partner calls: 180  (9.0 per user action) · busiest 25 ms of retries: 15 calls · spread over 616 ms
      timeline (calls per 50 ms): 10 17 18 18 5 4 20 20 22 15 24 6 1 
      wait before the first retry, per user action: mean 24 ms, spread (standard deviation) 21.7 ms

B. One retrying layer: the client does not retry; the app retries, bounded (3 attempts), still no waiting
  B. one layer, bounded                                      partner calls:  60  (3.0 per user action) · busiest 25 ms of retries: 12 calls · spread over 139 ms
      timeline (calls per 50 ms): 34 18 8 
      wait before the first retry, per user action: mean 28 ms, spread (standard deviation) 17.2 ms

C. + exponential backoff: wait 100 ms, then 200 ms
  C. one layer + backoff (100, 200 ms)                       partner calls:  60  (3.0 per user action) · busiest 25 ms of retries: 11 calls · spread over 364 ms
      timeline (calls per 50 ms): 16 4 14 6 0 0 14 6 
      wait before the first retry, per user action: mean 104 ms, spread (standard deviation) 2.2 ms

D. + full jitter: wait a random time between 0 and the backoff
  D. one layer + backoff + full jitter                       partner calls:  60  (3.0 per user action) · busiest 25 ms of retries:  9 calls · spread over 317 ms
      timeline (calls per 50 ms): 24 12 7 5 6 5 1 
      wait before the first retry, per user action: mean 64 ms, spread (standard deviation) 30.1 ms
  CHECK OK    A: two layers multiply: 3 x 3 = 9 calls per user action (180 = 180)
  CHECK OK    B: one bounded layer: 3 calls per user action (60 = 60)
  CHECK OK    C and D: backoff and jitter don't change the count, only the timing (60, 60)
  CHECK OK    C: without jitter every action waits almost the same time before retrying (spread 2.2 ms < 12 ms)
  CHECK OK    D: jitter spreads the waits widely (spread 30.1 ms > 20 ms, and more than twice C's 2.2 ms)

Fix: partner healthy, retry policy back to the default (no retries)
status=201 total=0.014941s
  CHECK OK    after the fix: payment 201
```
</details>

<a id="db-pool-timeout"></a>
### `db-pool-timeout`: Database failure 1: the application's own pool runs dry (HikariCP acquisition timeout)

**Proves:** when all 10 of app1's pooled connections are busy (here: waiting on a held table lock), further requests wait for the pool and fail after its 3 s connection-timeout, inside the app, while PostgreSQL itself reports no error and still accepts connections

**Cannot prove:** why the connections are busy (a lock, a slow query, a leak, too much traffic): pg_stat_activity and the slow-query log tell you

**Run it:** `./lab ex db-pool-timeout` · or `./lab break db-pool-timeout`, investigate, `./lab fix db-pool-timeout`

**Key commands:**

- `curl http://10.0.2.10:8080/admin/pool     # HikariCP's own counters`
- `SELECT state, wait_event_type, count(*) FROM pg_stat_activity WHERE usename='app' GROUP BY 1,2`

**Checks (5 of 5 passed in the recorded run):**

- ✅ HikariCP saw all 10 connections active and requests waiting
- ✅ requests beyond the pool failed with 500 after about 3 s
- ✅ the app log names the pool timeout (HikariCP, 3000 ms)
- ✅ PostgreSQL logged no error: the database itself was fine
- ✅ once the lock was released, the 10 waiting payments completed (201)

<details><summary>Real output of the recorded run</summary>

```text
1. Break: a session holds an exclusive lock on the payments table for 12 s

2. Twelve payments arrive at app1 at once (straight from the LB's network; app1's pool has 10 connections)
$ curl http://10.0.2.10:8080/admin/pool     # HikariCP's own counters
{"waiting":2,"served_by":"app1","total":10,"active":10,"idle":0}
$ SELECT state, wait_event_type, count(*) FROM pg_stat_activity WHERE usename='app' GROUP BY 1,2
 state  | wait_event_type | count 
--------+-----------------+-------
 active | Lock            |    10
(1 row)

results:
  status=201 total=10.734658
  status=201 total=10.773913
  status=201 total=10.777076
  status=201 total=10.782219
  status=201 total=10.787009
  status=201 total=10.789436
  status=201 total=10.801323
  status=201 total=10.820753
  status=201 total=10.840475
  status=201 total=10.841310
  status=500 total=3.028826
  status=500 total=3.031719
app1 log:   08:33:47.176 ERROR o.a.c.c.C.[.[.[.[dispatcherServlet] - Servlet.service() for servlet [dispatcherServlet] in context with path [] threw exception [Request processing failed: java.sql.SQLTransientConnectionException: app-pool - Connection is not available, request timed out after 3004ms (total=10, active=10, idle=0, waiting=0)] with root cause
PostgreSQL: (no errors)
  CHECK OK    HikariCP saw all 10 connections active and requests waiting
  CHECK OK    requests beyond the pool failed with 500 after about 3 s
  CHECK OK    the app log names the pool timeout (HikariCP, 3000 ms)
  CHECK OK    PostgreSQL logged no error: the database itself was fine
  CHECK OK    once the lock was released, the 10 waiting payments completed (201)
```
</details>

<a id="db-max-connections"></a>
### `db-max-connections`: Database failure 2: PostgreSQL refuses new connections (SQLSTATE 53300)

**Proves:** when the database server has no free connection slots for ordinary roles, PostgreSQL itself refuses the new connection with SQLSTATE 53300 (logged in PostgreSQL's own log), and the app that needed a new connection fails

**Cannot prove:** which client is using up the slots: pg_stat_activity (grouped by user and client address) shows that, and pool sizes x servers vs max_connections explains it

**Run it:** `./lab ex db-max-connections` · or `./lab break db-max-connections`, investigate, `./lab fix db-max-connections`

**Key commands:**

- `SHOW max_connections; SELECT usename, client_addr, count(*) FROM pg_stat_activity GROUP BY 1,2`

**Checks (5 of 5 passed in the recorded run):**

- ✅ PostgreSQL itself refused the connection: SQLSTATE 53300 in its own log
- ✅ the refusal reason: the remaining slots are reserved for superusers
- ✅ app2's error carries PostgreSQL's message (not just a pool timeout)
- ✅ the payment through app2 failed (500)
- ✅ after the fix: payment 201

<details><summary>Real output of the recorded run</summary>

```text
1. Break: max_connections = 14 (3 reserved for superusers, so 11 for 'app'); app1 holds 10, one more session holds the 11th
$ SHOW max_connections; SELECT usename, client_addr, count(*) FROM pg_stat_activity GROUP BY 1,2
14
 usename  | client_addr | count 
----------+-------------+-------
 app      | 10.0.2.10   |    10
 postgres |             |     2
(2 rows)


2. app2 starts, and needs its first database connection
status=500 total=1.163328s
app2 log:
  08:33:33.913 ERROR o.a.c.c.C.[.[.[.[dispatcherServlet] - Servlet.service() for servlet [dispatcherServlet] in context with path [] threw exception [Request processing failed: org.postgresql.util.PSQLException: FATAL: remaining connection slots are reserved for roles with the SUPERUSER attribute] with root cause
  org.postgresql.util.PSQLException: FATAL: remaining connection slots are reserved for roles with the SUPERUSER attribute
PostgreSQL log:
  2026-12-11 08:33:32.884 UTC [119] sqlstate=53300 FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
  CHECK OK    PostgreSQL itself refused the connection: SQLSTATE 53300 in its own log
  CHECK OK    the refusal reason: the remaining slots are reserved for superusers
  CHECK OK    app2's error carries PostgreSQL's message (not just a pool timeout)
  CHECK OK    the payment through app2 failed (500)

3. Fix: max_connections back to the default, database restarted, app2 and app3 back
status=201 total=0.025207s
  CHECK OK    after the fix: payment 201
```
</details>

<a id="idempotency-retry"></a>
### `idempotency-retry`: Idempotency: retrying a payment safely, without charging twice

**Proves:** a retry after a 504 is only safe if it reuses the same Idempotency-Key: with a new key the payment is recorded and charged twice; with the same key the server answers 409 while the first attempt is still running and then replays the original result: one row, one partner charge. Two identical requests at the same moment are charged once

**Cannot prove:** that the partner would not double-charge on its own: our app passes the key on, but whether the partner honours it is the partner's contract (our mock does not deduplicate)

**Run it:** `./lab ex idempotency-retry` · or `./lab break idempotency-retry`, investigate, `./lab fix idempotency-retry`

**Checks (8 of 8 passed in the recorded run):**

- ✅ naive retry: both attempts gave 504
- ✅ naive retry: the user was charged TWICE (2 approved rows, 2 partner charges)
- ✅ first attempt: 504 from the LB
- ✅ retry while the first is still running: 409, status PENDING, nothing charged again
- ✅ retry after it finished: 200 with the original result (APPROVED, replayed)
- ✅ exactly one row and one partner charge for this key (1 row, 1 charge)
- ✅ one request created the payment (201), the other was told it is in progress (409)
- ✅ double-click: one row, one partner charge (1, 1)

<details><summary>Real output of the recorded run</summary>

```text
Setup (as in lb-504): the partner takes 15 s, the app waits up to 30 s, the LB only 10 s

1. A naive client: it gets 504, and retries with a NEW key (same user, same amount)
first try  (naive-a-1796978283): status=504 total=10.011225s
retry      (naive-b-1796978283): status=504 total=10.016524s
database: 2 approved payments · partner charges: 1 + 1
  CHECK OK    naive retry: both attempts gave 504
  CHECK OK    naive retry: the user was charged TWICE (2 approved rows, 2 partner charges)

2. A safe client: it gets 504, and retries with the SAME key
first try:            status=504 total=10.013595s
retry (still running): {"id":"0400f2f6-cb1f-4345-ad06-b71787d7f1c3","status":"PENDING","partner_ref":null,"replayed":true,"served_by":"app2","detail":"a request with this Idempotency-Key is still in progress; retry later"} status=409 total=0.015265s
retry (after it ends): {"id":"0400f2f6-cb1f-4345-ad06-b71787d7f1c3","status":"APPROVED","partner_ref":"ptr_027b9f574a49","replayed":true,"served_by":"app3"} status=200 total=0.015139s
  CHECK OK    first attempt: 504 from the LB
  CHECK OK    retry while the first is still running: 409, status PENDING, nothing charged again
  CHECK OK    retry after it finished: 200 with the original result (APPROVED, replayed)
  CHECK OK    exactly one row and one partner charge for this key (1 row, 1 charge)

3. A double-click: two identical requests (same key) at the same moment, partner answering in 2 s
responses: status=201 status=409
  CHECK OK    one request created the payment (201), the other was told it is in progress (409)
  CHECK OK    double-click: one row, one partner charge (1, 1)

Fix: partner normal, app timeout back to 5 s
```
</details>

<a id="trace-request"></a>
### `trace-request`: Tracing: following one payment across the LB, the app, the database and the partner

**Proves:** one trace ID, created by the client in a W3C traceparent header, is carried through the LB (its log), continued by the app (spans for the request, the database statements and the partner call, in Jaeger) and passed on to the partner (its log, with the app's partner-call span as parent); the spans show where the app's time went

**Cannot prove:** anything a component doesn't report: the LB and the partner send no spans here, so their internal time, and the network time between components, appear only as gaps or in their own logs; and a trace that wasn't sampled or exported simply isn't there

**Run it:** `./lab ex trace-request` · or `./lab break trace-request`, investigate, `./lab fix trace-request`

**Key commands:**

- `curl -H 'traceparent: 00-a0db4411d6e99ef5245449ba9b13d07c-62106207cf222afb-01' -X POST https://api.example.com/v1/payments ...`

**Checks (5 of 5 passed in the recorded run):**

- ✅ the LB log carries the trace ID
- ✅ Jaeger has the trace: request, database and partner-call spans (5 spans)
- ✅ the app continued the client's trace: its request span's parent is the client's span (62106207cf222afb)
- ✅ the partner received the same trace ID
- ✅ the partner's parent span is exactly the app's partner-call span (c61006ee46428761 = c61006ee46428761)

<details><summary>Real output of the recorded run</summary>

```text
1. The client starts a trace: traceparent = 00-a0db4411d6e99ef5245449ba9b13d07c-62106207cf222afb-01
$ curl -H 'traceparent: 00-a0db4411d6e99ef5245449ba9b13d07c-62106207cf222afb-01' -X POST https://api.example.com/v1/payments ...
status=201 total=0.064194s

2. The LB's log line (the trace ID is captured in {...})
198.51.100.20:49422 [11/Dec/2026:08:44:17.155] fe_https~ be_app/app3 0/0/0/56/56 201 235 - - ---- 1/1/0/0/0 0/0 {00-a0db4411d6e99ef5245449ba9b13d07c-62106207cf222afb-01} "POST https://api.example.com/v1/payments HTTP/2.0"

3. The app's spans, from Jaeger's API (also visible at http://localhost:16686/trace/a0db4411d6e99ef5245449ba9b13d07c)
  +0 ms  54.6 ms  POST /v1/payments  [span e966e02e67d6d13d, parent 62106207cf222afb]
  +1 ms  0.27 ms  payments  [span f63333d997dcbf94, parent e966e02e67d6d13d]
  +1 ms  1.23 ms  INSERT payments.payments  [span 13e15c8a99eb6488, parent e966e02e67d6d13d]
  +3 ms  48.94 ms  POST  [span c61006ee46428761, parent e966e02e67d6d13d]
  +52 ms  0.88 ms  UPDATE payments.payments  [span f213f98a5b9d6ce3, parent e966e02e67d6d13d]

4. The partner's log line
08:44:17.167 partner: from 203.0.113.10:40558 "POST /v1/charge" 200 partner_ref=ptr_feaa6f24073a idempotency_key=trace-a0db4411d6e99ef5245449ba9b13d07c traceparent=00-a0db4411d6e99ef5245449ba9b13d07c-c61006ee46428761-01 bytes_in=90
  CHECK OK    the LB log carries the trace ID
  CHECK OK    Jaeger has the trace: request, database and partner-call spans (5 spans)
  CHECK OK    the app continued the client's trace: its request span's parent is the client's span (62106207cf222afb)
  CHECK OK    the partner received the same trace ID
  CHECK OK    the partner's parent span is exactly the app's partner-call span (c61006ee46428761 = c61006ee46428761)
(Gaps between spans, the LB's own time and the partner's internal time are not in the trace: see CANNOT PROVE.)
```
</details>


## 7. BGP, peering and VPN
_Lesson 1.6_

<a id="bgp-paths"></a>
### `bgp-paths`: BGP: two paths to region B, and why one is chosen

**Proves:** router A learns region B's prefix (10.1.0.0/16) twice over BGP, through private peering and through the VPN; it picks the peering path because of a higher local preference (200 vs 100), installs it in the kernel, and real traffic follows it hop by hop

**Cannot prove:** what happens on the public internet: this is BGP inside one organisation (AS 64500, iBGP), with lab timers; internet routing between providers adds eBGP, policies and many more paths

**Run it:** `./lab ex bgp-paths` · or `./lab break bgp-paths`, investigate, `./lab fix bgp-paths`

**Key commands:**

- `vtysh -c 'show bgp summary'`
- `vtysh -c 'show ip bgp'`
- `ip route show 10.1.0.0/16     # what BGP installed in the kernel`

**Checks (6 of 6 passed in the recorded run):**

- ✅ two BGP sessions established (peering and VPN), each receiving 1 prefix
- ✅ best path: via peering (10.255.1.2) with local preference 200
- ✅ backup path: via the VPN (10.255.0.2) with local preference 100
- ✅ the kernel route uses the peering link (peer0)
- ✅ traffic follows it: core router, router A, router B over peering, app-b
- ✅ region B's app answers, and sees app1's own address (no NAT between regions)

<details><summary>Real output of the recorded run</summary>

```text
1. BGP sessions on router A
$ vtysh -c 'show bgp summary'
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.255.0.2      4      64500      1824      1822       16    0    0 00:30:13            1        1 other region over
10.255.1.2      4      64500      1776      1790       16    0    0 00:00:02            1        1 other region over

2. The two paths to region B, and the chosen one (>)
$ vtysh -c 'show ip bgp'
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.0.0/16      0.0.0.0                  0         32768 i
 *>i 10.1.0.0/16      10.255.1.2               0    200      0 i
 * i                  10.255.0.2               0    100      0 i
$ ip route show 10.1.0.0/16     # what BGP installed in the kernel
10.1.0.0/16 nhid 43 via 10.255.1.2 dev peer0 proto bgp metric 20 

3. Real traffic: app1 -> region B's app
hops: 10.0.2.1,10.0.1.20,10.255.1.2,10.1.1.10
{"status": "ok", "region": "B", "served_by": "app-b", "from": "10.0.2.10"}
  CHECK OK    two BGP sessions established (peering and VPN), each receiving 1 prefix
  CHECK OK    best path: via peering (10.255.1.2) with local preference 200
  CHECK OK    backup path: via the VPN (10.255.0.2) with local preference 100
  CHECK OK    the kernel route uses the peering link (peer0)
  CHECK OK    traffic follows it: core router, router A, router B over peering, app-b
  CHECK OK    region B's app answers, and sees app1's own address (no NAT between regions)
```
</details>

<a id="bgp-failover"></a>
### `bgp-failover`: BGP: the peering link fails, and traffic moves to the VPN

**Proves:** when the preferred path fails, BGP notices (hold timer, here 3 s), withdraws that path and installs the backup; traffic flows again over the VPN after a short outage; when the link returns, the preferred path comes back

**Cannot prove:** how long it takes in production: with default timers (keepalive 60 s, hold 180 s) and no BFD, detection can take minutes; the lab uses 1 s / 3 s

**Run it:** `./lab ex bgp-failover` · or `./lab break bgp-failover`, investigate, `./lab fix bgp-failover`

**Checks (6 of 6 passed in the recorded run):**

- ✅ the outage was short (failed probes: 2, under 24 = 6 s)
- ✅ BGP logged the peering session going down (ADJCHANGE ... Down)
- ✅ best path is now the VPN (10.255.0.2): the only path left, and best
- ✅ traffic now goes through the tunnel: hop 3 is 10.255.0.2
- ✅ after the outage, region B answers again
- ✅ back on peering

<details><summary>Real output of the recorded run</summary>

```text
1. Before: best path via peering
hops: 10.0.2.1,10.0.1.20,10.255.1.2,10.1.1.10

2. Break: the peering link goes down; app1 asks region B every 0.25 s
probes: 58 ok, 2 failed; outage 2.3 s (first to last failed probe)
2026/12/11 08:32:52 BGP: [PXVXG-TFNNT] %ADJCHANGE: neighbor 10.255.1.2(rtr-b) in vrf default Down BGP Notification send

3. After: BGP's choice and the path
Paths: (1 available, best #1, table default)
    10.255.0.2 from 10.255.0.2 (10.255.1.2)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
hops: 10.0.2.1,10.0.1.20,10.255.0.2,10.1.1.10
  CHECK OK    the outage was short (failed probes: 2, under 24 = 6 s)
  CHECK OK    BGP logged the peering session going down (ADJCHANGE ... Down)
  CHECK OK    best path is now the VPN (10.255.0.2): the only path left, and best
  CHECK OK    traffic now goes through the tunnel: hop 3 is 10.255.0.2
  CHECK OK    after the outage, region B answers again

4. Fix: the peering link is back, and the preferred path returns
hops: 10.0.2.1,10.0.1.20,10.255.1.2,10.1.1.10
  CHECK OK    back on peering
```
</details>

<a id="bgp-withdraw"></a>
### `bgp-withdraw`: BGP: region B withdraws its route, and region A has no path at all

**Proves:** when region B stops advertising 10.1.0.0/16, router A removes it from both paths and from the kernel; traffic now fails at once with 'no route' from router A, though every link is still up

**Cannot prove:** why a route was withdrawn (a config change, a policy, a failed router): BGP logs and change records tell you

**Run it:** `./lab ex bgp-withdraw` · or `./lab break bgp-withdraw`, investigate, `./lab fix bgp-withdraw`

**Key commands:**

- `router bgp 64500 / no network 10.1.0.0/16     # on router B`
- `curl -v http://10.1.1.10:8080/health     # from app1`

**Checks (5 of 5 passed in the recorded run):**

- ✅ router A no longer has the prefix
- ✅ and no kernel route for it
- ✅ both BGP sessions are still up (it's a withdrawal, not a link failure)
- ✅ app1's request fails at once: no route to host / unreachable
- ✅ region B reachable again

<details><summary>Real output of the recorded run</summary>

```text
1. Break: router B stops advertising 10.1.0.0/16 (the links stay up)
$ router bgp 64500 / no network 10.1.0.0/16     # on router B
router A, show ip bgp 10.1.0.0/16: % Network not in table
router A, kernel route: (none)
10.255.0.2      4      64500      1828      1825       16    0    0 00:30:16            0        1 other region over
10.255.1.2      4      64500      1781      1794       16    0    0 00:00:05            0        1 other region over
$ curl -v http://10.1.1.10:8080/health     # from app1
* connect to 10.1.1.10 port 8080 from 10.0.2.10 port 49890 failed: Network is unreachable
curl: (7) Failed to connect to 10.1.1.10 port 8080 after 0 ms: Could not connect to server
  CHECK OK    router A no longer has the prefix
  CHECK OK    and no kernel route for it
  CHECK OK    both BGP sessions are still up (it's a withdrawal, not a link failure)
  CHECK OK    app1's request fails at once: no route to host / unreachable

2. Fix: router B advertises again
  CHECK OK    region B reachable again
```
</details>

<a id="vpn-tunnel"></a>
### `vpn-tunnel`: VPN: what the internet sees vs what travels inside the tunnel, and the tunnel's smaller MTU

**Proves:** over the VPN, the internet path (wan0) carries only encrypted UDP between the two tunnel endpoints (203.0.113.20 <-> .30, port 51820), while inside the tunnel (wg0) the original TCP between 10.0.2.10 and 10.1.1.10 is visible; the tunnel's MTU (1420) is smaller than the link's (1500), so a 1400-byte don't-fragment ping fits over peering but not through the VPN

**Cannot prove:** that the tunnel is secure in every respect: it shows encryption and routing, not key management, peer authentication policy or the endpoints' own security

**Run it:** `./lab ex vpn-tunnel` · or `./lab break vpn-tunnel`, investigate, `./lab fix vpn-tunnel`

**Key commands:**

- `wg show wg0`
- `ip route get 10.1.1.10     # in app1`

**Checks (7 of 7 passed in the recorded run):**

- ✅ outside the tunnel: only UDP between the endpoints, port 51820
- ✅ outside: no sign of the inner addresses (10.0.2.10, 10.1.1.10)
- ✅ inside the tunnel: the original TCP from 10.0.2.10 to 10.1.1.10:8080
- ✅ over peering a 1400-byte DF ping fits
- ✅ through the tunnel it doesn't: the router reports the smaller MTU (1420)
- ✅ 1392 bytes (exactly 1420 on the wire) fits through the tunnel
- ✅ the learned path MTU (1420) is cached in app1's routing table

<details><summary>Real output of the recorded run</summary>

```text
1. Over peering: a 1400-byte ping with don't-fragment set
1408 bytes from 10.1.1.10: icmp_seq=1 ttl=61 time=0.115 ms
1 packets transmitted, 1 received, 0% packet loss, time 0ms

2. Break: peering down, so traffic uses the VPN
hops: 10.0.2.1,10.0.1.20

3. One request, captured outside the tunnel (wan0) and inside it (wg0) on router A
outside (wan0):
  08:44:26.279845 IP 203.0.113.30.51820 > 203.0.113.20.51820: UDP, length 112
  08:44:26.279886 IP 203.0.113.20.51820 > 203.0.113.30.51820: UDP, length 112
  08:44:26.280164 IP 203.0.113.30.51820 > 203.0.113.20.51820: UDP, length 96
  08:44:26.280243 IP 203.0.113.20.51820 > 203.0.113.30.51820: UDP, length 96
inside (wg0):
  08:44:27.378646 IP 10.0.2.10.57810 > 10.1.1.10.8080: Flags [S], seq 2508860696, win 64240, options [mss 1460,sackOK,TS val 654136391 ecr 0,nop,wscale 7], length 0
  08:44:27.378781 IP 10.1.1.10.8080 > 10.0.2.10.57810: Flags [S.], seq 2743462017, ack 2508860697, win 65160, options [mss 1460,sackOK,TS val 4225181084 ecr 654136391,nop,wscale 7], length 0
  08:44:27.378805 IP 10.0.2.10.57810 > 10.1.1.10.8080: Flags [.], ack 1, win 502, options [nop,nop,TS val 654136391 ecr 4225181084], length 0
  08:44:27.378825 IP 10.0.2.10.57810 > 10.1.1.10.8080: Flags [P.], seq 1:85, ack 1, win 502, options [nop,nop,TS val 654136391 ecr 4225181084], length 84: HTTP: GET /health HTTP/1.1
$ wg show wg0
    endpoint: 203.0.113.30:51820
    latest handshake: 1 minute, 36 seconds ago
    transfer: 612.09 KiB received, 590.37 KiB sent

4. The same 1400-byte don't-fragment ping, now through the tunnel
From 10.0.1.20 icmp_seq=1 Frag needed and DF set (mtu = 1420)
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
1392 bytes (1392 + 28 = 1420): 1400 bytes from 10.1.1.10: icmp_seq=1 ttl=61 time=0.253 ms
1 packets transmitted, 1 received, 0% packet loss, time 0ms
  CHECK OK    outside the tunnel: only UDP between the endpoints, port 51820
  CHECK OK    outside: no sign of the inner addresses (10.0.2.10, 10.1.1.10)
  CHECK OK    inside the tunnel: the original TCP from 10.0.2.10 to 10.1.1.10:8080
  CHECK OK    over peering a 1400-byte DF ping fits
  CHECK OK    through the tunnel it doesn't: the router reports the smaller MTU (1420)
  CHECK OK    1392 bytes (exactly 1420 on the wire) fits through the tunnel

5. app1 now remembers the smaller path MTU for this destination (Linux caches it, typically for 10 minutes)
$ ip route get 10.1.1.10     # in app1
10.1.1.10 via 10.0.2.1 dev app0 src 10.0.2.10 uid 0 
    cache expires 599sec mtu 1420 
  CHECK OK    the learned path MTU (1420) is cached in app1's routing table

6. Fix: peering back, cached path MTU flushed
```
</details>


## 8. The three incidents, end to end
_Lesson 1.8_

<a id="incident-1-missing-intermediate"></a>
### `incident-1-missing-intermediate`: Incident 1 (lesson 1.8): the mobile app can't pay, a certificate error

**Proves:** walking the ladder top-down finds the layer: the name resolves, TCP connects, and TLS fails because the LB sends its certificate without the intermediate; serving the full chain fixes it, confirmed by the same commands

**Cannot prove:** why some browsers kept working in the real incident: browsers may fetch a missing intermediate themselves (via the certificate's AIA field) or have it cached; our lab has no internet and our certificates carry no AIA, so here every client fails

**Run it:** `./lab ex incident-1-missing-intermediate` · or `./lab break incident-1-missing-intermediate`, investigate, `./lab fix incident-1-missing-intermediate`

**Key commands:**

- `openssl s_client -connect 203.0.113.50:443 -servername api.example.com`
- `openssl s_client -connect 203.0.113.50:443 -servername api.example.com`

**Checks (7 of 7 passed in the recorded run):**

- ✅ name resolves
- ✅ TCP connects
- ✅ TLS fails: only depth 0 sent, verify error 21
- ✅ the Java client fails with PKIX path building (SunCertPathBuilderException)
- ✅ the LB's file holds 1 certificate, not 2
- ✅ confirm: depth 0 and 1 sent, verify return code 0
- ✅ confirm: the Java client pays again

<details><summary>Real output of the recorded run</summary>

```text
SYMPTOM: users of the mobile app report 'payment failed: certificate error'
    caused by: sun.security.validator.ValidatorException: PKIX path building failed: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target
      caused by: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target

EVIDENCE, top-down
1. Name:  203.0.113.50   (resolves: DNS is fine)
2. Reach: Connection to 203.0.113.50 443 port [tcp/*] succeeded!
3. TLS:
$ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
 0 s:CN=api.example.com
Verification error: unable to verify the first certificate
Verify return code: 21 (unable to verify the first certificate)
4. The LB's certificate file contains 1 certificate(s) (expected 2: server + intermediate)

DIAGNOSIS: the LB serves its certificate without the intermediate, so clients can't build a path to the root they trust
  CHECK OK    name resolves
  CHECK OK    TCP connects
  CHECK OK    TLS fails: only depth 0 sent, verify error 21
  CHECK OK    the Java client fails with PKIX path building (SunCertPathBuilderException)
  CHECK OK    the LB's file holds 1 certificate, not 2

FIX: serve the full chain (server certificate + intermediate)

CONFIRM: the same commands
$ openssl s_client -connect 203.0.113.50:443 -servername api.example.com
 0 s:CN=api.example.com
 1 s:O=Pulse Lab (lab only), CN=Pulse Lab Intermediate CA
Verify return code: 0 (ok)
OK HTTP_2 200 {"served_by":"app1","status":"ok"}
  CHECK OK    confirm: depth 0 and 1 sent, verify return code 0
  CHECK OK    confirm: the Java client pays again
```
</details>

<a id="incident-2-pool-limit"></a>
### `incident-2-pool-limit`: Incident 2 (lesson 1.8): one payment in three fails: pools over the database's limit

**Proves:** following the evidence from the LB down to the database finds the cause: one app server can't get any database connection because the other two pools already use every slot (3 servers x pool 10 > max_connections - reserved); shrinking the pools to fit fixes it

**Cannot prove:** the right pool size for production: it also depends on query time, concurrency and headroom for deploys (when old and new servers overlap)

**Run it:** `./lab ex incident-2-pool-limit` · or `./lab break incident-2-pool-limit`, investigate, `./lab fix incident-2-pool-limit`

**Checks (7 of 7 passed in the recorded run):**

- ✅ symptom: 6 payments succeed, 3 fail
- ✅ the LB shows all 3 failures came from app3
- ✅ app3's error is PostgreSQL refusing the connection
- ✅ PostgreSQL logged SQLSTATE 53300
- ✅ app1 and app2 hold 10 each; app3 none
- ✅ confirm: all 9 payments succeed
- ✅ confirm: every app server has its 6 connections

<details><summary>Real output of the recorded run</summary>

```text
SYMPTOM: support reports that some payments fail, about one in three
9 payments:    6 status=201    3 status=500 

EVIDENCE, top-down
1-3. Name, TCP, TLS: fine (the requests reach the LB and get an answer from an app)
4. LB log, server and status for the 9 payments:    3 be_app/app1 201    3 be_app/app2 201    3 be_app/app3 500 
5. app3 log: PSQLException: FATAL: remaining connection slots are reserved for roles with the SUPERUSER attribute
6. PostgreSQL log: 2026-12-11 08:39:27.715 UTC [114] sqlstate=53300 FATAL:  remaining connection slots are reserved for roles with the SUPERUSER attribute
7. Connections per app server: 10.0.2.10|10 10.0.2.11|10 ; max_connections = 23 (3 reserved for superusers)

DIAGNOSIS: 3 servers x pool 10 = 30 connections wanted, but only 20 are available to the app role; app3 got none
  CHECK OK    symptom: 6 payments succeed, 3 fail
  CHECK OK    the LB shows all 3 failures came from app3
  CHECK OK    app3's error is PostgreSQL refusing the connection
  CHECK OK    PostgreSQL logged SQLSTATE 53300
  CHECK OK    app1 and app2 hold 10 each; app3 none

FIX: size the pools to fit: 3 servers x 6 = 18 <= 20

CONFIRM
9 payments:    9 status=201 
connections per app server: 10.0.2.10|6 10.0.2.11|6 10.0.2.12|6 
  CHECK OK    confirm: all 9 payments succeed
  CHECK OK    confirm: every app server has its 6 connections

Cleanup: max_connections and pool size back to the defaults
```
</details>

<a id="incident-3-partner-no-timeout"></a>
### `incident-3-partner-no-timeout`: Incident 3 (lesson 1.8): payments hang, then 504: a partner call without a timeout

**Proves:** the evidence chain from the LB to the partner shows the app waiting on a slow partner with no effective timeout, longer than the LB waits; a short partner timeout makes the app fail fast with a clear error instead of leaving users with a 504

**Cannot prove:** what the right timeout is: it comes from the partner's normal latency and our users' patience; and a timeout alone doesn't tell the user whether the charge went through (see idempotency-retry)

**Run it:** `./lab ex incident-3-partner-no-timeout` · or `./lab break incident-3-partner-no-timeout`, investigate, `./lab fix incident-3-partner-no-timeout`

**Checks (7 of 7 passed in the recorded run):**

- ✅ symptom: 504 after about 10 s
- ✅ the LB timed out waiting for the app (flags sH)
- ✅ an app server is still holding a connection to the partner
- ✅ the partner received the call and is slow (waiting 25 s)
- ✅ with the timeout: a clear error after about 3 s instead of a 504 at 10 s
- ✅ the app log names the cause: HttpTimeoutException
- ✅ confirm: payment 201

<details><summary>Real output of the recorded run</summary>

```text
SYMPTOM: payments spin for 10 seconds, then fail
status=504 total=10.013152s

EVIDENCE, top-down
1-3. Name, TCP, TLS: fine (the client got a quick TLS connection and an HTTP answer from the LB)
4. LB log: 198.51.100.20:42794 [11/Dec/2026:08:40:18.068] fe_https~ be_app/app1 1/0/0/-1/10004 504 198 - - sH-- 1/1/0/0/0 0/0 {} "POST https://api.example.com/v1/payments HTTP/2.0"
5. App servers' open connections to the partner, still waiting:
   0      0      [::ffff:10.0.2.10]:45004 [::ffff:203.0.113.200]:443 
6. Partner log: 08:40:18.518 partner: from 203.0.113.10:40151 "POST /v1/charge" waiting 25s (switch) idempotency_key=ex-1796978418037667000 traceparent=00-bf5592aaf220301a49294b468c949a48-4abfeafe8c09ff46-03

DIAGNOSIS: the partner is slow (25 s), the app's partner timeout is 120 s, and the LB gives up at 10 s: 504
  CHECK OK    symptom: 504 after about 10 s
  CHECK OK    the LB timed out waiting for the app (flags sH)
  CHECK OK    an app server is still holding a connection to the partner
  CHECK OK    the partner received the call and is slow (waiting 25 s)

FIX: give the partner call a short timeout (3 s), so the app fails fast
status=500 total=3.312459s
app log: HttpTimeoutException: request timed out
  CHECK OK    with the timeout: a clear error after about 3 s instead of a 504 at 10 s
  CHECK OK    the app log names the cause: HttpTimeoutException

CONFIRM: when the partner recovers, payments succeed (the timeout stays in place)
status=201 total=0.454408s
  CHECK OK    confirm: payment 201

Cleanup: the app's default partner timeout (5 s)
```
</details>


## 9. What if…?
_All of Part 1_

<a id="whatif-nat-down"></a>
### `whatif-nat-down`: What if the NAT gateway stops? Predict first

**Proves:** the NAT sits only on the outbound path: with it stopped, users still reach the LB and the apps (health checks pass), but every payment fails at the partner call; after it restarts, its table is empty, so the first call on an old pooled connection can be reset (as in nat-idle-reset) and a fresh one succeeds

**Cannot prove:** how a managed cloud NAT gateway fails or fails over (the lab's NAT is one container); and the exact symptom depends on cache state: if an app's 30 s JVM DNS cache has expired, even the partner lookup hangs, because the internal resolver also reaches ns1 through the NAT, and the user gets a 504 from the LB instead (seen in a real run)

**Run it:** `./lab ex whatif-nat-down` · or `./lab break whatif-nat-down`, investigate, `./lab fix whatif-nat-down`

**Checks (4 of 4 passed in the recorded run):**

- ✅ (a) inbound still works: health 200 (the NAT isn't on the inbound path)
- ✅ (b) the payment fails: 500 (the partner can't be reached)
- ✅ the app names a timeout on the partner connection
- ✅ payments recover (the last of 3 succeeds; an earlier one may hit a stale pooled connection)

<details><summary>Real output of the recorded run</summary>

```text
PREDICT: if the NAT stops, which of these still work? (a) the site's health page (b) a payment
(Think: is the NAT on the inbound path, the outbound path, or both?)

RUN: the NAT gateway stops
(a) health:  status=200 total=0.010512s
(b) payment: status=500 total=5.059213s
app log: HttpTimeoutException: request timed out

OBSERVE
  CHECK OK    (a) inbound still works: health 200 (the NAT isn't on the inbound path)
  CHECK OK    (b) the payment fails: 500 (the partner can't be reached)
  CHECK OK    the app names a timeout on the partner connection
(Had the app's DNS cache expired, the lookup itself would hang too: the internal resolver also goes out through the NAT.)

RECOVER: the NAT starts again with an empty translation table
next 3 payments: status=500 status=500 status=201
  CHECK OK    payments recover (the last of 3 succeeds; an earlier one may hit a stale pooled connection)
```
</details>

<a id="whatif-app-killed"></a>
### `whatif-app-killed`: What if an app server dies while users are paying? Predict first

**Proves:** under steady traffic, killing one of three app servers affects only requests in the window before the health checks mark it down; in our tested setup (HAProxy 3.2, this lab's settings) the LB retried those requests elsewhere, so users saw delays rather than errors; after the server is marked down, requests are fast again

**Cannot prove:** the exact number of failed requests in production: it depends on traffic, health-check interval and the LB's retry settings (ours: checks every 2 s, down after 2 failures, HAProxy's default retries)

**Run it:** `./lab ex whatif-app-killed` · or `./lab break whatif-app-killed`, investigate, `./lab fix whatif-app-killed`

**Checks (7 of 7 passed in the recorded run):**

- ✅ the load really ran (128 requests)
- ✅ the LB marked app2 DOWN
- ✅ failures (if any) stop within 9 s of the kill
- ✅ from 9 s after the kill, every request succeeds (0 failures)
- ✅ the kill was felt: failures or slow (> 1 s) requests right after it (0 failed, 4 slow)
- ✅ requests started 9 s or more after the kill are fast (0 slow)
- ✅ app2 serves again

<details><summary>Real output of the recorded run</summary>

```text
PREDICT: 4 users each send a request every 0.2 s for 16 s; after 5 s one of the three app servers dies. How many fail, and for how long?

RUN: app2 is killed

OBSERVE
128 requests, 0 not 200; last failure none s after the kill
LB: [WARNING]  (1550) : Server be_app/app2 is DOWN, reason: Layer4 timeout, check duration: 2001ms. 2 active and 0
requests slower than 1 s that started right after the kill: 4 (slowest: 8.05 s); started 9 s or more after it: 0
  CHECK OK    the load really ran (128 requests)
  CHECK OK    the LB marked app2 DOWN
  CHECK OK    failures (if any) stop within 9 s of the kill
  CHECK OK    from 9 s after the kill, every request succeeds (0 failures)
  CHECK OK    the kill was felt: failures or slow (> 1 s) requests right after it (0 failed, 4 slow)
  CHECK OK    requests started 9 s or more after the kill are fast (0 slow)

RECOVER
  CHECK OK    app2 serves again
```
</details>

<a id="whatif-dns-down"></a>
### `whatif-dns-down`: What if the authoritative DNS server goes down? Predict first

**Proves:** ns1 serves BOTH our public name and the partner's name, so its outage threatens both the users' lookups and our own outbound call; while both resolvers hold the answers in cache (IPv4 A and IPv6 AAAA), payments keep working; once the users' cached answer expires (here: flushed), they can't resolve the site at all

**Cannot prove:** how long a real outage stays hidden, or exactly how the failure looks: it depends on each resolver's TTL countdown and its retry state (here the user saw a timeout rather than a quick SERVFAIL; the clean SERVFAIL signature is in dns-servfail), and some resolvers serve stale answers on purpose (RFC 8767)

**Run it:** `./lab ex whatif-dns-down` · or `./lab break whatif-dns-down`, investigate, `./lab fix whatif-dns-down`

**Checks (5 of 5 passed in the recorded run):**

- ✅ the cached answer is still served (TTL counting down)
- ✅ payments still work
- ✅ then no answer for the user (SERVFAIL or a timeout, depending on the resolver's retry state)
- ✅ and users can't reach the site (curl exit 6)
- ✅ resolves again

<details><summary>Real output of the recorded run</summary>

```text
Both names live on ns1: api.example.com (users -> us) and api.partner.example (us -> partner)

PREDICT: ns1 (the authoritative server) goes down. Can users still pay? For how long?

RUN: ns1 stops
user's resolver: api.example.com.	300	IN	A	203.0.113.50
payment: status=201 total=0.064233s
  CHECK OK    the cached answer is still served (TTL counting down)
  CHECK OK    payments still work

When the cached answer expires (here: flushed instead of waiting up to 300 s)
user's resolver: ;; communications error to 198.51.100.53#53: timed out
curl exit: 6
  CHECK OK    then no answer for the user (SERVFAIL or a timeout, depending on the resolver's retry state)
  CHECK OK    and users can't reach the site (curl exit 6)

RECOVER
  CHECK OK    resolves again
```
</details>

