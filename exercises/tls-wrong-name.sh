TITLE="TLS failure: the certificate is for a different name"
SEGMENT="TCP and TLS (lesson 1.2)"
PROVES="the certificate chain is valid, but not for the name the client asked for"
CANNOT="whether DNS sent you to the wrong server, or the right server has the wrong certificate"
source "$LAB/exercises/_tls.sh"
do_break() { lb_cert lb-wrongname.pem; }
do_run() { tls_failure_run lb-wrongname.pem "no alternative certificate subject name matches" "No subject alternative DNS name matching api.example.com"; }
