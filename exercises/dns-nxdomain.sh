TITLE="DNS failure 1: NXDOMAIN, the name does not exist"
SEGMENT="DNS (lesson 1.1)"
PROVES="the DNS system answered, and the answer is 'no such name' (status NXDOMAIN, with the zone's SOA as proof)"
CANNOT="whether you mistyped the name or the record was deleted: both look the same"
do_break() { echo "(the 'break' is a typo: ask for apii.example.com)"; }
do_fix()   { :; }
do_run() {
  say "1. Ask for a name that doesn't exist"
  cmd "dig apii.example.com"
  local out; out=$(client dig apii.example.com); grep -E "status:|IN\s+SOA|^;; SERVER" <<<"$out"
  say "2. What the application sees"
  cmd "curl https://apii.example.com/health"
  local c; c=$(client curl -sS https://apii.example.com/health 2>&1); echo "$c"; local rc; client curl -sS -o /dev/null https://apii.example.com/health 2>/dev/null; rc=$?
  check "dig: status NXDOMAIN" has "status: NXDOMAIN" "$out"
  check "dig: the SOA of example.com comes back as proof" has "example.com\..*SOA" "$out"
  check "curl: exit 6, could not resolve host" equals "$rc" 6
}
