#!/usr/bin/env python3
"""Build docs/PRACTICAL-GUIDE.md from real exercise runs (captures/exercises/*.json).

Maintainers' tool: run `./lab test` first, then `python3 docs/make_guide.py`. Every expected result in the guide
is the output of that real run; nothing is written by hand.
"""
import json
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
CAP = ROOT / "captures" / "exercises"
OUT = ROOT / "docs" / "PRACTICAL-GUIDE.md"

GROUPS = [
    ("1. DNS", "Lesson 1.1", ["dns-ttl", "dns-nxdomain", "dns-servfail", "dns-timeout", "dns-stale", "dns-split", "dns-jvm-cache"]),
    ("2. TCP and TLS", "Lesson 1.2", ["tcp-handshake", "tcp-reset", "tls-inspect", "tls-missing-intermediate", "tls-wrong-name",
                                      "tls-expired", "tls-plain-http", "tls-decrypt-keylog"]),
    ("3. Firewalls", "Lesson 1.3", ["fw-drop-reject", "fw-icmp-ratelimit", "fw-stateful", "fw-conntrack-full"]),
    ("4. NAT", "Lesson 1.4", ["nat-two-sides", "nat-idle-reset", "nat-port-exhaustion"]),
    ("5. Load balancer", "Lesson 1.5", ["lb-roundrobin", "lb-health", "lb-502", "lb-504", "lb-xff"]),
    ("6. Connections, pools, retries and tracing", "Lessons 1.7 and 1.8",
     ["conn-cold-warm", "http-versions-loss", "retry-storm", "db-pool-timeout", "db-max-connections", "idempotency-retry", "trace-request"]),
    ("7. BGP, peering and VPN", "Lesson 1.6", ["bgp-paths", "bgp-failover", "bgp-withdraw", "vpn-tunnel"]),
    ("8. The three incidents, end to end", "Lesson 1.8",
     ["incident-1-missing-intermediate", "incident-2-pool-limit", "incident-3-partner-no-timeout"]),
    ("9. What if…?", "All of Part 1", ["whatif-nat-down", "whatif-app-killed", "whatif-dns-down"]),
]

INTRO = """# pulse-lab practical guide (Part 1: Networking)

_Generated from real runs of every exercise ({when}, commit `{commit}`). The outputs below are what the lab printed; your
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

"""


def strip_header(out: str) -> str:
    """The run output without its own header lines (shown separately) and without trailing blank lines."""
    lines = [l for l in out.splitlines() if not re.match(r"^(=== |PROVES: |CANNOT PROVE: )", l)]
    return "\n".join(lines).strip()


def main():
    try:
        commit = subprocess.check_output(["git", "-C", str(ROOT), "rev-parse", "--short", "HEAD"], text=True).strip()
    except Exception:
        commit = "unknown"
    runs = {p.stem: json.loads(p.read_text()) for p in CAP.glob("*.json")}
    when = max((r.get("ran_at", "") for r in runs.values()), default="")[:10]
    md = [INTRO.format(when=when, commit=commit), "## Contents"]
    for title, lesson, names in GROUPS:
        md.append(f"- **{title}** ({lesson}): " + ", ".join(f"[`{n}`](#{n})" for n in names))
    missing = []
    for title, lesson, names in GROUPS:
        md.append(f"\n## {title}\n_{lesson}_\n")
        for n in names:
            r = runs.get(n)
            if not r:
                missing.append(n)
                continue
            ok = sum(1 for c in r["checks"] if c["ok"])
            md.append(f'<a id="{n}"></a>\n### `{n}`: {r["title"]}\n')
            md.append(f"**Proves:** {r['proves']}\n")
            md.append(f"**Cannot prove:** {r['cannot_prove']}\n")
            md.append(f"**Run it:** `./lab ex {n}` · or `./lab break {n}`, investigate, `./lab fix {n}`\n")
            if r["commands"]:
                md.append("**Key commands:**\n")
                md += [f"- `{c}`" for c in r["commands"]]
                md.append("")
            md.append(f"**Checks ({ok} of {len(r['checks'])} passed in the recorded run):**\n")
            md += [f"- {'✅' if c['ok'] else '❌'} {c['check']}" for c in r["checks"]]
            md.append("\n<details><summary>Real output of the recorded run</summary>\n\n```text")
            md.append(strip_header(r["output"]))
            md.append("```\n</details>\n")
    if missing:
        raise SystemExit("missing runs (run ./lab test first): " + ", ".join(missing))
    OUT.write_text("\n".join(md) + "\n")
    print(f"wrote {OUT.relative_to(ROOT)}: {sum(len(g[2]) for g in GROUPS)} exercises")


if __name__ == "__main__":
    main()
