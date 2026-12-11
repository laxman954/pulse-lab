TITLE="Incident 1 (lesson 1.8): the mobile app can't pay, a certificate error"
SEGMENT="The three incidents, end to end (lesson 1.8)"
PROVES="walking the ladder top-down finds the layer: the name resolves, TCP connects, and TLS fails because the LB sends its certificate without the intermediate; serving the full chain fixes it, confirmed by the same commands"
CANNOT="why some browsers kept working in the real incident: browsers may fetch a missing intermediate themselves (via the certificate's AIA field) or have it cached; our lab has no internet and our certificates carry no AIA, so here every client fails"
source "$LAB/exercises/_tls.sh"
do_break() { lb_cert lb-nochain.pem; }
do_run() {
  do_break
  say "SYMPTOM: users of the mobile app report 'payment failed: certificate error'"
  show_java >/dev/null; tail -2 <<<"$JAVA_OUT"
  say "EVIDENCE, top-down"
  echo "1. Name:  $(client dig +short api.example.com)   (resolves: DNS is fine)"
  local nc; nc=$(in_ns client nc -vz -w 3 203.0.113.50 443 2>&1 | tail -1); echo "2. Reach: $nc"
  echo "3. TLS:"; show_openssl; local certs; certs=$(grep -c "BEGIN CERTIFICATE" "$LAB/state/pki/active/lb.pem")
  echo "4. The LB's certificate file contains $certs certificate(s) (expected 2: server + intermediate)"
  say "DIAGNOSIS: the LB serves its certificate without the intermediate, so clients can't build a path to the root they trust"
  check "name resolves" equals "$(client dig +short api.example.com)" 203.0.113.50
  check "TCP connects" has "succeeded" "$nc"
  check "TLS fails: only depth 0 sent, verify error 21" has "Verify return code: 21" "$OSSL"
  check "the Java client fails with PKIX path building (SunCertPathBuilderException)" has "SunCertPathBuilderException" "$JAVA_OUT"
  check "the LB's file holds 1 certificate, not 2" equals "$certs" 1
  say "FIX: serve the full chain (server certificate + intermediate)"
  do_fix
  say "CONFIRM: the same commands"
  show_openssl; show_java >/dev/null; tail -1 <<<"$JAVA_OUT"
  check "confirm: depth 0 and 1 sent, verify return code 0" bash -c "grep -q '1 s:' <<<\"\$0\" && grep -q 'Verify return code: 0' <<<\"\$0\"" "$OSSL"
  check "confirm: the Java client pays again" has "^OK" "$JAVA_OUT"
}
