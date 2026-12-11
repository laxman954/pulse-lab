TITLE="TLS failure: the server forgets to send the intermediate certificate"
SEGMENT="TCP and TLS (lesson 1.2; incident 1 in lesson 1.8)"
PROVES="the client could not build a path from the server certificate to a root it trusts"
CANNOT="by itself, whether the root, the intermediate or the server's configuration is at fault: openssl s_client shows what was actually sent"
source "$LAB/exercises/_tls.sh"
do_break() { lb_cert lb-nochain.pem; }
do_run() { tls_failure_run lb-nochain.pem "unable to get local issuer certificate" "SunCertPathBuilderException"; }
