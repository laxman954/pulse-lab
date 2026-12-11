#!/bin/bash
# The lab's own certificate authority (root -> intermediate -> server certificates).
# Generated on first `lab up` into state/pki (git-ignored), never trusted outside the lab. `lab reset` deletes it.
set -euo pipefail
cd /pki
[ -f root.crt ] && { echo "pki: already present"; exit 0; }
umask 077
key() { openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1" 2>/dev/null; }
key root.key
openssl req -x509 -new -key root.key -out root.crt -days 3650 -subj "/O=Pulse Lab (lab only)/CN=Pulse Lab Root CA" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
key int.key
openssl req -new -key int.key -out int.csr -subj "/O=Pulse Lab (lab only)/CN=Pulse Lab Intermediate CA"
openssl x509 -req -in int.csr -CA root.crt -CAkey root.key -CAcreateserial -out int.crt -days 1825 2>/dev/null \
  -extfile <(printf "basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid")
leaf() {
  key "$2.key"
  openssl req -new -key "$2.key" -out "$2.csr" -subj "/CN=$1"
  openssl x509 -req -in "$2.csr" -CA int.crt -CAkey int.key -CAcreateserial -out "$2.crt" -days 397 2>/dev/null \
    -extfile <(printf "subjectAltName=DNS:$1\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid")
}
leaf api.example.com lb
leaf api.partner.example partner
cat lb.crt int.crt lb.key > lb.pem              # HAProxy: certificate + intermediate + key
cat partner.crt int.crt > partner-chain.crt      # partner: certificate + intermediate
rm -f ./*.csr ./*.srl
chmod 644 root.crt int.crt lb.crt partner.crt partner-chain.crt
chmod 640 lb.pem partner.key
echo "pki: created (root, intermediate, api.example.com, api.partner.example)"
