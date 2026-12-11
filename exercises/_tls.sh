# Shared by the TLS failure exercises.
do_fix() { lb_cert lb.pem; }
show_curl() { cmd "curl https://api.example.com/health"; local c; c=$(client curl -sS -o /dev/null https://api.example.com/health 2>&1); CURL_RC=$?; CURL_OUT=$(head -1 <<<"$c"); echo "$CURL_OUT"; }
show_java() { cmd "jclient get https://api.example.com/health   # the Java mobile client"; JAVA_OUT=$(docker exec pulse-jclient jclient get https://api.example.com/health 2>&1); echo "$JAVA_OUT"; }
show_openssl() { cmd "openssl s_client -connect 203.0.113.50:443 -servername api.example.com"; OSSL=$(client sh -c "openssl s_client -connect 203.0.113.50:443 -servername api.example.com </dev/null 2>&1"); grep -E "^ *[0-9] s:|^Verify return code|Verification error" <<<"$OSSL"; }
confirm_fixed() {
  say "Fix: the LB serves the correct certificate again"; do_fix
  local c j; c=$(client curl -sS -o /dev/null -w "%{http_code}" https://api.example.com/health 2>&1); j=$(docker exec pulse-jclient jclient get https://api.example.com/health 2>&1)
  echo "curl: $c · jclient: $(head -c 70 <<<"$j")"
  check "after the fix: curl 200" equals "$c" 200; check "after the fix: Java client OK" has "^OK" "$j"
}
tls_failure_run() { # pem curl-pattern java-pattern
  say "1. Break: the LB now serves $1"; do_break
  say "2. curl (OpenSSL)"; show_curl
  say "3. The Java client (a real JVM)"; show_java
  say "4. What the server actually sent"; show_openssl
  check "curl: exit 60 '$2'" bash -c "[ $CURL_RC -eq 60 ] && grep -q '$2' <<<\"\$0\"" "$CURL_OUT"
  check "Java: javax.net.ssl.SSLHandshakeException at the top of the chain" has "^javax.net.ssl.SSLHandshakeException" "$(sed -n 2p <<<"$JAVA_OUT")"
  check "Java: the chain names '$3'" has "$3" "$JAVA_OUT"
  confirm_fixed
}
