# pulse-lab: a hands-on networking lab

**Break a real payment system on your own machine, then debug it from the evidence.** DNS, TLS, firewalls, NAT, load balancers, connection pools, retries, tracing, BGP and VPN: 44 exercises, each one checked automatically.

This is the lab from **The Pulse: Networking Fundamentals**, Part 1 of the Backend Engineering video series by [Lekshmana](https://www.youtube.com/@lekshmana_in) on YouTube.

| | |
|---|---|
| **Watch the hands-on session** | [Networking, Hands-On: Break and Debug a Real Payment System](https://youtu.be/qBTKimDmwHU) |
| **The lessons behind it** | [The Pulse: Networking Fundamentals (playlist)](https://www.youtube.com/playlist?list=PLd7ybbdAYRTY) |
| **Every exercise, with real output** | [`docs/PRACTICAL-GUIDE.md`](docs/PRACTICAL-GUIDE.md) |
| **Seen an error? Look it up** | [`docs/ERRORS.md`](docs/ERRORS.md): each message, what it means, how to confirm and fix |
| **On Windows?** | [`docs/WINDOWS.md`](docs/WINDOWS.md) (runs inside WSL 2) |

**Coming from the YouTube session?** This repository is the exact lab used in it. Clone the `part-1` tag to get the same version as the video, then follow the [Part 1 practical guide](https://github.com/laxman954/pulse-lab/blob/part-1/docs/PRACTICAL-GUIDE.md) (all 44 exercises) and look up any failure in the [error catalogue](docs/ERRORS.md):
```
git clone --branch part-1 https://github.com/laxman954/pulse-lab.git
```

One payment request crosses DNS, TLS, firewalls, a load balancer, three Java app servers, PostgreSQL, a NAT gateway and a partner API, plus BGP and a VPN to a second region. Every piece is a real program in a container, on its own isolated network, with the same names and addresses as the lessons. Most exercises break one part on purpose, show exactly how the failure looks, find the cause, fix it and check their own evidence; the others let you watch one mechanism at work (tracing, round-robin, TTLs, the TLS handshake, BGP path choice). Every exercise checks its own evidence.

![The lab's system: clients reach the load balancer over HTTPS, the load balancer spreads requests over three Java app servers, which use PostgreSQL, call the payment partner through the NAT gateway, and reach a second region over BGP peering or a WireGuard VPN](docs/images/system.png)

## Errors you will see, cause and fix
Each of these is produced for real in the lab, explained, and fixed (look any of them up in the [error catalogue](docs/ERRORS.md)): `NXDOMAIN` · `SERVFAIL` · DNS timeout · `Connection refused` · `Connection reset by peer` · `Network is unreachable` · curl exit codes 6, 7, 28, 56, 60 · `certificate has expired` · `unable to get local issuer certificate` (missing intermediate) · `no alternative certificate subject name` · Java `PKIX path building failed` · HTTP 502, 503 and 504 from the load balancer · HikariCP `Connection is not available` · PostgreSQL `SQLSTATE 53300` · NAT port exhaustion · a spoofed `X-Forwarded-For` · the VPN's smaller MTU · retry storms and duplicate payments.

## What it looks like
Real output from `./lab ex dns-servfail` (trimmed):
```diff
  1. Break: the authoritative server (ns1, 203.0.113.53) goes down; the resolver's cache is empty
  $ dig +tries=1 +timeout=20 api.example.com
- ;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 7161
  (answered after 1 s: the resolver tried, gave up, and said so)
  $ dig @203.0.113.53 api.example.com     # ask the authoritative server yourself
- ;; no servers could be reached
    CHECK OK    dig: status SERVFAIL (the resolver answered)
    CHECK OK    asking ns1 directly: no answer at all
    CHECK OK    curl: exit 6, could not resolve host

  2. Fix: ns1 back; confirm
+ ;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 38234
+   CHECK OK    after the fix: status NOERROR
```
Red: the failure. Green: the same check after the fix. Grey: commands and the lab's own checks (`CHECK OK` means the lab confirmed what it expected to see).

## Who it's for
- Backend developers who want to see what "DNS", "TLS handshake" or "502 from the load balancer" really look like when they fail.
- DevOps, SRE and support engineers practising a calm, evidence-first way to debug.
- Students who have watched the lessons and want to try it with their own hands.

**You need:** basic terminal use (`cd`, running a command, reading its output). No networking or Java experience is required: the exercises show every command, and the guide explains every result.

**Debugging method used throughout:** symptom → evidence → diagnosis → fix → confirm, working top-down: name → reach → TLS → HTTP → load balancer → app → database.

## Safe by design
- **Lab only.** Every name and address is reserved for documentation or private use (`example.com`, RFC 5737, RFC 1918). The networks are isolated: nothing in the lab can reach the real internet or your machine, and nothing outside can reach in (except the tracing UI, published on your own machine's loopback address only). `./lab verify` proves it.
- **Synthetic data only.** No real payments, partners or credentials.
- **Generated on your machine, never committed:** the lab's certificate authority, TLS keys, WireGuard keys and database passwords (created by `./lab up` under `state/` and in `.env`, both git-ignored).
- **Attack-style demos** (reading plain HTTP, decrypting a TLS capture) run only inside the lab, on the lab's own traffic. The TLS session secrets they record are deleted when the exercise ends.
- **Least privilege.** Each service drops the network-admin capability before it starts. The routers keep `NET_ADMIN` (routing is their job). The two BGP routers also get `NET_RAW` and `SYS_ADMIN`, which FRR needs to start its daemons; that is the only exception, and no container runs privileged.

## Requirements
| | |
|---|---|
| **macOS** (Apple silicon or Intel) | [Colima](https://github.com/abiosoft/colima) + Docker CLI + Docker Compose (e.g. `brew install colima docker docker-compose`), or Docker Desktop |
| **Linux** | Docker Engine + the Compose plugin |
| **Windows** 10/11 | WSL 2 (Ubuntu) + Docker Desktop with WSL integration; run everything in the Ubuntu terminal, in your Linux home folder. Step by step: [`docs/WINDOWS.md`](docs/WINDOWS.md) |
| **Resources** | 4 CPUs and 8 GB RAM for Docker (Colima: `colima start --cpu 4 --memory 8 --disk 60`); about 4 GB of disk for the images |
| **Host tools** | bash, git, curl, openssl, awk (present on macOS and Linux by default) |
| **Network** | internet access while building (images and packages are downloaded once); none afterwards |

On macOS with Homebrew's `docker-compose`, tell Docker where the plugin is (once):
```
mkdir -p ~/.docker && echo '{ "cliPluginsExtraDirs": ["/opt/homebrew/lib/docker/cli-plugins"] }' > ~/.docker/config.json
```

## Quick start
Following a video? Use `git clone --branch part-1 …` instead, so everything matches the screen (see [Versions and updates](#versions-and-updates)).
```
git clone https://github.com/laxman954/pulse-lab.git && cd pulse-lab
./lab doctor     # Docker and the kernel features the exercises use
./lab up         # the first run builds the images (5-10 min), then starts everything and waits until a payment works
./lab verify     # 86 checks: every allowed path works, every forbidden path fails the expected way
./lab pay        # one payment, and what DNS, the LB, the app, the NAT, the partner and the database saw
./lab ex list    # the 44 exercises
./lab ex dns-servfail
```

## New here? Your first hour
You don't need to watch the videos first: every exercise prints what it does, checks its own evidence, and says what it proves and what it cannot prove.

1. `./lab pay`: one payment, and what each component saw. This is the "normal" picture to compare failures with.
2. `./lab ex dns-nxdomain`, then `./lab ex dns-servfail`: two DNS failures that look alike to an app but have different causes.
3. `./lab ex fw-drop-reject`: three network errors (timeout, refused, no route) and what each one tells you.
4. `./lab ex tls-expired`: a certificate error, read the way you would in production.
5. `./lab ex lb-504`: a timeout at the load balancer, and the payment that went through anyway.
6. Then try one without help: `./lab break dns-servfail`, find the cause with your own commands, and `./lab fix dns-servfail`.

## Topics, exercises and the lesson behind each
Each topic has a free video lesson (5 to 26 minutes) that explains the idea before you break it.

| Topic | Exercises | Lesson |
|---|---|---|
| DNS | `dns-*`, `whatif-dns-down` | [1.1 DNS Explained Step by Step](https://youtu.be/PS_ISztm6aY) |
| TCP and TLS | `tcp-*`, `tls-*` | [1.2 How TLS Really Works](https://youtu.be/pOND02Bvv7I) |
| Firewalls | `fw-*` | [1.3 Firewalls Explained](https://youtu.be/lqp8zHooOk4) |
| NAT | `nat-*`, `whatif-nat-down` | [1.4 NAT Explained](https://youtu.be/4tjPjQK_aw0) |
| Load balancers | `lb-*`, `whatif-app-killed` | [1.5 Load Balancers Explained](https://youtu.be/bcoSLJOs86A) |
| BGP, peering and VPN | `bgp-*`, `vpn-tunnel` | [1.6 BGP Explained](https://youtu.be/Mm7SIOLakDg) |
| Connections, pools, timeouts and retries | `conn-cold-warm`, `http-versions-loss`, `db-*`, `retry-storm`, `idempotency-retry` | [1.7 HTTP/2, HTTP/3, Keep-Alive, Timeouts and Retries](https://youtu.be/d0vqvSsoBvw) |
| Debugging a whole request | `trace-request`, `incident-*` | [1.8 What Happens When You Tap Pay?](https://youtu.be/f6zuEEVH7X4) |

## Commands
| Command | What it does |
|---|---|
| `./lab up` | Build if needed, create keys and certificates, start all 18 containers, wait until a payment succeeds end to end |
| `./lab verify` | Prove the topology: routes, hop-by-hop paths, BGP sessions, allowed and forbidden paths, isolation |
| `./lab pay` | One payment, with every component's view of it |
| `./lab ex list` | List the exercises |
| `./lab ex NAME` | Run one exercise: break → evidence (checked) → fix → confirm (observation exercises: show → evidence (checked)). Output saved to `captures/exercises/NAME.txt` and `.json` |
| `./lab break NAME` / `./lab fix NAME` | Break it yourself, investigate with your own commands, then put it right |
| `./lab test` | Run all 44 exercises one after another (about 13 minutes) |
| `./lab sh NAME` | A shell inside a component (`client`, `lb`, `app1`, `db`, `nat`, `core-router`, `rtr-a`, …) |
| `./lab status` | What is running |
| `./lab doctor` | Check Docker and the kernel features |
| `./lab down` | Stop and remove the containers (database kept) |
| `./lab reset` | Remove everything the lab created: containers, database, keys, certificates, captures (`.env` is kept) |

Tracing UI (Jaeger): http://localhost:16686, published on your machine's loopback address only.

## The system
| Network | Addresses | Who is in it |
|---|---|---|
| `users` (the internet, users' side) | `198.51.100.0/24` | client `.20`, Java client `.21`, user's resolver `.53`, internet router `.1` |
| `wan` (the internet, our side) | `203.0.113.0/24` | LB `.50`, NAT `.10`, DNS ns1 `.53`, partner `.200`, router A `.20`, router B `.30` |
| `pub` (public subnet) | `10.0.1.0/24` | LB `.5`, NAT `.10`, core router `.1`, internal resolver `.53`, router A `.20` |
| `app` (private subnet) | `10.0.2.0/24` | app1–3 `.10–.12`, Jaeger `.100`, core router `.1` |
| `data` (data subnet) | `10.0.3.0/24` | PostgreSQL `.10`, core router `.1` |
| `peering` (private link to region B) | `10.255.1.0/24` | router A `.1`, router B `.2` |
| `regionb` (region B) | `10.1.1.0/24` | router B `.1`, app-b `.10` |

**Firewall policy:**
- users reach only the LB (443) and the DNS server;
- LB → apps `:8080` only;
- apps → database `:5432` only;
- apps → internet `:443` only, through the NAT;
- apps → region B `:8080`;
- nothing new comes in through the NAT;
- region B can't start connections into region A.

## Exercises (44)
DNS (7) · TCP and TLS (8) · firewall (4) · NAT (3) · load balancer (5) · connections, pools, idempotency and tracing (7) · BGP and VPN (4) · the three incidents from lesson 1.8 (3) · "what if" scenarios (3). Each one states what it **proves** and what it **cannot prove**. Details and real output for every exercise: [`docs/PRACTICAL-GUIDE.md`](docs/PRACTICAL-GUIDE.md).

## Troubleshooting
| Symptom | Cause and fix |
|---|---|
| `docker: unknown command: docker compose` | the Compose plugin isn't found: see Requirements (macOS + Homebrew) |
| `./lab up` says "not ready after 180 s" | run `./lab status`, and check a failing component with `docker logs pulse-<name>`. A first build on a slow connection can also take longer: run `./lab up` again |
| "Could not resolve host" everywhere after `git pull`, `git rebase` or a branch switch | some configuration files are mounted one by one; git replaced them, and the running containers still see the old, deleted copy. Run `docker compose up -d --force-recreate` (or `./lab down && ./lab up`) |
| `./lab doctor` reports WireGuard or netem as NO (Linux) | load the modules on the host: `sudo modprobe wireguard sch_netem` |
| Port 16686 already in use | another program uses it; stop it, or change Jaeger's published port in `compose.yaml` |
| An exercise fails once | most exercises involve real timeouts; run it again with `./lab ex NAME`. If it keeps failing, its output in `captures/exercises/` shows which check failed and why |
| An exercise was interrupted | run `./lab fix NAME` to undo its break |

## Teardown
```
./lab down                     # stop the lab (database kept)
./lab reset                    # also delete the database, keys, certificates and captures
docker image rm $(docker image ls -q 'pulse-lab/*') $(docker image ls -q jaegertracing/jaeger)   # remove the images
colima stop                    # macOS + Colima: stop the VM (colima delete removes it)
```

## Component versions
All base images are pinned by digest (`images/*/Dockerfile`, `compose.yaml`), and downloaded artifacts are checksum-verified. Main components: HAProxy 3.2, PostgreSQL 16, Java 21 + Spring Boot 3.5, NSD + Unbound, FRR 10.2, WireGuard, curl 8.14 with HTTP/3, OpenTelemetry Java agent 2.34.0, Jaeger 2.23.0. Distribution packages (Alpine, Debian) come from their repositories at build time.

## Repository layout
| Path | Contents |
|---|---|
| `compose.yaml` | networks, addresses and components: the whole system in one file |
| `config/` | firewall rules (`nft/`), DNS zones and resolvers (`dns/`), LB (`lb/`), database (`db/`), BGP (`frr/`), region B's app (`regionb/`) |
| `images/` | the component images, including the Java payment API (`app/`), the Java client (`jclient/`) and the mock partner |
| `scripts/` | `net-init` (routes at start-up, then drops admin rights), `verify`, `pay`, `doctor`, `certs` |
| `exercises/` | one file per exercise: proves / cannot prove, break, fix, run |
| `docs/` | the practical guide (and the script that builds it from real exercise output), the error catalogue, the Windows guide, the diagram |
| `state/`, `captures/`, `.env` | created on your machine; never committed |

## Versions and updates
The lab grows with the series. Each part of the series is released as a **git tag** that matches its videos exactly, and is never changed afterwards:

| Tag | Matches | Status |
|---|---|---|
| `part-1` | Part 1 Networking: lessons 1.1–1.8 and the hands-on session | released |
| `part-2`, … | later parts of the series | will be added as each part is published |

- **Following a video?** Use the tag for that part, so everything matches the screen:
  ```
  git clone --branch part-1 https://github.com/laxman954/pulse-lab.git
  ```
- **Want the newest version?** Use `main`. It always contains every released part. New parts **add** components and exercises; Part 1's names, addresses and exercises stay the same.
- **Fixes after a release** are made on `main` and listed in [`CHANGELOG.md`](CHANGELOG.md). If one matters for a part's videos, it gets a new tag (for example `part-1.1`) and the old tag stays as it was.
- **Updating a clone:** `./lab down`, `git pull`, then `./lab up` (rebuilds only what changed). To start completely fresh: `./lab reset`.

Click **Watch → Custom → Releases** at the top of the GitHub page to be told when a new part is released.

## Using it in a class or workshop
- Each learner runs the lab on their own machine (see Requirements); `./lab doctor` tells them in a minute whether their machine is ready.
- A good session order: watch a lesson, run its exercises, then use `./lab break NAME` and let learners find the cause themselves before `./lab fix NAME`.
- `./lab test` runs every exercise with its checks, so an instructor can confirm a classroom machine works end to end.
- The MIT licence lets you use and adapt it; please credit the series. GitHub's **Cite this repository** button gives a ready citation.

## How this lab was made
Designed, reviewed and tested by Lekshmana, with AI assistance (Anthropic's Claude) for writing code and documentation; commits made with that help say "Co-Authored-By: Claude". Before each release, the lab is built from a fresh clone and every exercise is run with its automatic checks. Every output in the practical guide is real output from the lab.

## Help and feedback
- **Something doesn't work?** First see [Troubleshooting](#troubleshooting), then [open an issue](https://github.com/laxman954/pulse-lab/issues/new/choose). Include your operating system, the output of `./lab doctor`, and the exercise name.
- **Questions about a lesson:** comment on the YouTube video, so other learners see the answer too.
- **Contributing a fix:** see [`CONTRIBUTING.md`](CONTRIBUTING.md). Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).
- **Security:** see [`SECURITY.md`](SECURITY.md).

If the lab helped you, a ⭐ on GitHub helps other learners find it.

## Licence
MIT (see `LICENSE`). The lessons and videos are © Lekshmana; the lab code is free to use, change and share under the MIT licence.
