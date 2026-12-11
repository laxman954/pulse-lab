# pulse-lab

The "user taps Pay" system from the **Enterprise Backend Engineering** series (Part 1: Networking), built as a real lab you can run, break and debug on your own machine.

One payment request crosses DNS, TLS, firewalls, a load balancer, three Java app servers, PostgreSQL, a NAT gateway and a partner API, plus BGP and a VPN to a second region. Every piece is a real program in a container, on its own isolated network, with the same names and addresses as the lessons. **44 exercises** let you break each part on purpose, see exactly how the failure looks, find the cause and fix it. Each exercise checks its own evidence.

- **Practical guide (every exercise, with real output):** [`docs/PRACTICAL-GUIDE.md`](docs/PRACTICAL-GUIDE.md)
- **Status:** Part 1 complete. Later parts of the series extend this lab without changing Part 1's addresses (tag `part-1`).

## Safe by design
- **Lab only.** Every name and address is reserved for documentation or private use (`example.com`, RFC 5737, RFC 1918). The networks are isolated: nothing in the lab can reach the real internet or your machine, and nothing outside can reach in. `./lab verify` proves it.
- **Synthetic data only.** No real payments, partners or credentials.
- **Generated on your machine, never committed:** the lab's certificate authority, TLS keys, WireGuard keys and database passwords (created by `./lab up` under `state/` and in `.env`, both git-ignored).
- **Attack-style demos** (reading plain HTTP, decrypting a TLS capture) run only inside the lab, on the lab's own traffic. The TLS session secrets they record are deleted when the exercise ends.
- **Least privilege.** Each service drops the network-admin capability before it starts. The routers keep `NET_ADMIN` (routing is their job). The two BGP routers also get `NET_RAW` and `SYS_ADMIN`, which FRR needs to start its daemons; that is the only exception, and no container runs privileged.

## Requirements
| | |
|---|---|
| **macOS** (Apple silicon or Intel) | [Colima](https://github.com/abiosoft/colima) + Docker CLI + Docker Compose (e.g. `brew install colima docker docker-compose`), or Docker Desktop |
| **Linux** | Docker Engine + the Compose plugin |
| **Windows** | Docker Desktop with WSL 2; run the commands in a WSL terminal |
| **Resources** | 4 CPUs and 8 GB RAM for Docker (Colima: `colima start --cpu 4 --memory 8 --disk 60`); about 4 GB of disk for the images |
| **Host tools** | bash, git, curl, openssl, awk (present on macOS and Linux by default) |
| **Network** | internet access while building (images and packages are downloaded once); none afterwards |

On macOS with Homebrew's `docker-compose`, tell Docker where the plugin is (once):
```
mkdir -p ~/.docker && echo '{ "cliPluginsExtraDirs": ["/opt/homebrew/lib/docker/cli-plugins"] }' > ~/.docker/config.json
```

## Quick start
```
git clone https://github.com/<owner>/pulse-lab.git && cd pulse-lab
./lab doctor     # Docker and the kernel features the exercises use
./lab up         # the first run builds the images (5-10 min), then starts everything and waits until a payment works
./lab verify     # 86 checks: every allowed path works, every forbidden path fails the expected way
./lab pay        # one payment, and what DNS, the LB, the app, the NAT, the partner and the database saw
./lab ex list    # the 44 exercises
./lab ex dns-servfail
```

## Commands
| Command | What it does |
|---|---|
| `./lab up` | Build if needed, create keys and certificates, start all 18 containers, wait until a payment succeeds end to end |
| `./lab verify` | Prove the topology: routes, hop-by-hop paths, BGP sessions, allowed and forbidden paths, isolation |
| `./lab pay` | One payment, with every component's view of it |
| `./lab ex list` | List the exercises |
| `./lab ex NAME` | Run one exercise: break → evidence (checked) → fix → confirm. Output saved to `captures/exercises/NAME.txt` and `.json` |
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

## Versions
All base images are pinned by digest (`images/*/Dockerfile`, `compose.yaml`), and downloaded artifacts are checksum-verified. Main components: HAProxy 3.2, PostgreSQL 16, Java 21 + Spring Boot 3.5, NSD + Unbound, FRR 10.2, WireGuard, curl 8.14 with HTTP/3, OpenTelemetry Java agent 2.34.0, Jaeger 2.23.0. Distribution packages (Alpine, Debian) come from their repositories at build time.

## Repository layout
| Path | Contents |
|---|---|
| `compose.yaml` | networks, addresses and components: the whole system in one file |
| `config/` | firewall rules (`nft/`), DNS zones and resolvers (`dns/`), LB (`lb/`), database (`db/`), BGP (`frr/`), region B's app (`regionb/`) |
| `images/` | the component images, including the Java payment API (`app/`), the Java client (`jclient/`) and the mock partner |
| `scripts/` | `net-init` (routes at start-up, then drops admin rights), `verify`, `pay`, `doctor`, `certs` |
| `exercises/` | one file per exercise: proves / cannot prove, break, fix, run |
| `docs/` | the practical guide, and the script that builds it from real exercise output |
| `state/`, `captures/`, `.env` | created on your machine; never committed |

## Licence
MIT (see `LICENSE`).
