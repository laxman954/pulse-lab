TITLE="TLS: inspect the certificate chain the LB sends"
SEGMENT="TCP and TLS (lesson 1.2)"
PROVES="what the server actually sends: the server certificate, the intermediate, the TLS version, and the result of checking them against this client's trust store"
CANNOT="whether every client will trust it: each one checks against its own trust store (OS, browser, JVM)"
source "$LAB/exercises/_tls.sh"
do_break() { echo "(observation only: nothing to break)"; }
do_run() {
  say "1. Ask for the chain"
  show_openssl; grep -m1 -E "^New, TLSv" <<<"$OSSL"
  check "depth 0: the server certificate for api.example.com" has "0 s:CN *= *api.example.com" "$OSSL"
  check "depth 1: the intermediate is sent too" has "1 s:O *= *Pulse Lab \(lab only\), CN *= *Pulse Lab Intermediate CA" "$OSSL"
  check "verified against the lab root: return code 0" has "Verify return code: 0 \(ok\)" "$OSSL"
  check "TLS 1.3" has "TLSv1.3" "$OSSL"
}
