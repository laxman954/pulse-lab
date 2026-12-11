# pulse-lab

The "user taps Pay" system from the **Enterprise Backend Engineering** series, built as a real lab you can run, break and debug on your own machine.

> **Status: Part 1, milestone M1 (walking skeleton).** The networks, routers, firewalls, NAT, DNS, load balancer, one app server, the database and the partner are working, and the topology is verified. The exercises (DNS, TLS, firewall, NAT, load balancer, connections, BGP/VPN, the three incidents) are added after the M1 review.

Everything is **lab-only**:
- every name and address is from documentation-reserved ranges (`example.com`, RFC 5737, RFC 1918);
- every network is isolated, with no route to the real internet;
- all data is synthetic;
- keys and certificates are generated on your machine and never trusted outside the lab.

## The system

```
 users 198.51.100.0/24                wan 203.0.113.0/24                       pub 10.0.1.0/24       app 10.0.2.0/24
 ┌────────────────┐   ┌──────────┐   ┌───────────────────────────────┐       ┌──────────────┐      ┌───────────────┐
 │ client     .20 │──▶│ internet │──▶│ load balancer .50 ── pub .5   │──────▶│ core router  │─────▶│ app1  .10     │
 │ resolver   .53 │   │ router .1│   │ NAT .10 ────────── pub .10 ◀──│───────│ .1 / .1 / .1 │◀─────│               │
 └────────────────┘   └──────────┘   │ partner .200   ns1 (DNS) .53  │       │ firewall     │      └───────────────┘
                                     └───────────────────────────────┘       │              │      data 10.0.3.0/24
                                                                             │              │─────▶ database .10
                                                                             └──────────────┘      internal resolver 10.0.1.53
```

| Rule | Where it's enforced |
|---|---|
| From the internet, only the load balancer (`:443`, TCP and UDP) and the public DNS are reachable | internet router + the LB's own edge rules |
| LB → app `:8080` only | core router |
| app → database `:5432` only | core router + PostgreSQL `pg_hba.conf` |
| app → internet `:443` only, through the NAT (`203.0.113.10`) | core router + NAT |
| Nothing new comes in through the NAT | NAT |

The full interface and route table is in the series' reference system.

## Requirements
- **macOS:** Colima (or Docker Desktop) + Docker CLI + Docker Compose. Tested on Apple silicon, Colima with 4 CPUs and 8 GB RAM.
- **Linux:** Docker Engine + Compose. **Windows:** Docker Desktop with WSL 2.
- Run `./lab doctor` to check the kernel features (nftables, conntrack, `tc netem`, WireGuard).

## Use
```
./lab up       # build, create the lab's certificates, start, wait until a request succeeds end to end
./lab verify   # prove the topology: allowed paths work, prohibited paths fail the expected way
./lab pay      # one payment, and what DNS, the LB, the app, the NAT, the partner and the database saw
./lab sh lb    # a shell inside a component
./lab down     # stop (database kept)    ./lab reset   # remove everything, including keys and data
```

## Repository layout
- `compose.yaml`: networks, addresses, components.
- `config/`: firewall rules (`nft/`), DNS zones and resolvers (`dns/`), the load balancer (`lb/`), the database (`db/`).
- `images/`: the component images, including the Java 21 / Spring Boot payment API (`app/`) and the mock partner.
- `scripts/`: `net-init` (routes at start-up, then drops admin rights), `verify`, `pay`, `doctor`, `certs`.

Later parts of the series extend this lab without changing Part 1's addresses (tag `part-1`).
