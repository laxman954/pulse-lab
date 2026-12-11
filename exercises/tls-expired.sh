TITLE="TLS failure: the certificate has expired"
SEGMENT="TCP and TLS (lesson 1.2)"
PROVES="the certificate's validity period is over, or the client's clock is wrong"
CANNOT="which of the two: compare the certificate's dates with the client's clock"
source "$LAB/exercises/_tls.sh"
do_break() { lb_cert lb-expired.pem; }
do_run() { tls_failure_run lb-expired.pem "certificate has expired" "CertificateExpiredException"; }
