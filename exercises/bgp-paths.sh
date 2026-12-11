TITLE="BGP: two paths to region B, and why one is chosen"
SEGMENT="BGP, peering and VPN (lesson 1.6)"
PROVES="router A learns region B's prefix (10.1.0.0/16) twice over BGP, through private peering and through the VPN; it picks the peering path because of a higher local preference (200 vs 100), installs it in the kernel, and real traffic follows it hop by hop"
CANNOT="what happens on the public internet: this is BGP inside one organisation (AS 64500, iBGP), with lab timers; internet routing between providers adds eBGP, policies and many more paths"
do_break() { echo "(observation only: nothing to break)"; }
do_fix()   { :; }
do_run() {
  say "1. BGP sessions on router A"
  cmd "vtysh -c 'show bgp summary'"
  local s; s=$(docker exec pulse-rtr-a vtysh -c "show bgp summary" | grep -E "^Neighbor|^10\.255"); echo "$s"
  say "2. The two paths to region B, and the chosen one (>)"
  cmd "vtysh -c 'show ip bgp'"
  local t; t=$(docker exec pulse-rtr-a vtysh -c "show ip bgp" | grep -E "Network|10\.[01]\.0\.0|^ \* i"); echo "$t"
  cmd "ip route show 10.1.0.0/16     # what BGP installed in the kernel"
  local k; k=$(docker exec pulse-rtr-a ip route show 10.1.0.0/16); echo "$k"
  say "3. Real traffic: app1 -> region B's app"
  local h r; h=$(hops_to_b); r=$(regionb_get); echo "hops: $h"; echo "$r"
  check "two BGP sessions established (peering and VPN), each receiving 1 prefix" bash -c "[ \$(grep -cE '^10\.255\.[01]\.2 .* 1 +1 ' <<<\"\$0\") -eq 2 ]" "$s"
  check "best path: via peering (10.255.1.2) with local preference 200" has "\*>i 10\.1\.0\.0/16 +10\.255\.1\.2 +0 +200" "$t"
  check "backup path: via the VPN (10.255.0.2) with local preference 100" has "\* i +10\.255\.0\.2 +0 +100" "$t"
  check "the kernel route uses the peering link (peer0)" has "via 10\.255\.1\.2 dev peer0 proto bgp" "$k"
  check "traffic follows it: core router, router A, router B over peering, app-b" equals "$h" "10.0.2.1,10.0.1.20,10.255.1.2,10.1.1.10"
  check "region B's app answers, and sees app1's own address (no NAT between regions)" has '"from": "10.0.2.10"' "$r"
}
