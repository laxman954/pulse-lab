TITLE="DNS: split-horizon, the same name gives different answers inside and outside"
SEGMENT="DNS (lesson 1.1)"
PROVES="the answer depends on which resolver you ask: outside users get the public address, our servers get the private one"
CANNOT="which answer a given machine will use: check its /etc/resolv.conf (and any VPN that changes it)"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
do_run() {
  say "1. From outside (the user's machine, resolver 198.51.100.53)"
  cmd "dig +short api.example.com"
  local out in; out=$(client dig +short api.example.com); echo "$out"
  say "2. From inside (an app server's network, internal resolver 10.0.1.53)"
  cmd "dig +short api.example.com      # run inside app1's network"
  in=$(in_ns app1 dig +short api.example.com); echo "$in"
  check "outside: the public address 203.0.113.50" equals "$out" 203.0.113.50
  check "inside: the LB's private address 10.0.1.5" equals "$in" 10.0.1.5
}
