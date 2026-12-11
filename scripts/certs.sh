#!/bin/bash
# The lab's own certificate authority (root -> intermediate -> server certificates), plus the deliberately
# broken variants used by the TLS exercises. Generated into state/pki (git-ignored), never trusted outside
# the lab. Safe to re-run: only missing files are created. `lab reset` deletes everything.
set -euo pipefail
cd /pki
umask 077
made=()
key() { openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1" 2>/dev/null; }
ext_leaf() { printf "subjectAltName=DNS:%s\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid" "$1"; }

if [ ! -f root.crt ]; then
  key root.key
  openssl req -x509 -new -key root.key -out root.crt -days 3650 -subj "/O=Pulse Lab (lab only)/CN=Pulse Lab Root CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
  key int.key
  openssl req -new -key int.key -out int.csr -subj "/O=Pulse Lab (lab only)/CN=Pulse Lab Intermediate CA"
  openssl x509 -req -in int.csr -CA root.crt -CAkey root.key -CAcreateserial -out int.crt -days 1825 2>/dev/null \
    -extfile <(printf "basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid")
  made+=(root intermediate)
fi

# leaf NAME FILE [extra x509 args...]: a server certificate signed by the intermediate
leaf() {
  local name=$1 out=$2; shift 2
  [ -f "$out.crt" ] && return 0
  key "$out.key"
  openssl req -new -key "$out.key" -out "$out.csr" -subj "/CN=$name"
  openssl x509 -req -in "$out.csr" -CA int.crt -CAkey int.key -CAcreateserial -out "$out.crt" "$@" 2>/dev/null \
    -extfile <(ext_leaf "$name")
  made+=("$out")
}
leaf api.example.com     lb        -days 397
leaf api.partner.example partner   -days 397
leaf www.example.com     wrongname -days 397                                              # TLS exercise: wrong name
leaf api.example.com     expired   -not_before 20250101000000Z -not_after 20250401000000Z  # TLS exercise: expired

# What HAProxy loads: certificate + chain + key, one file per variant
[ -f lb.pem ]           || cat lb.crt int.crt lb.key > lb.pem                    # correct: leaf + intermediate
[ -f lb-nochain.pem ]   || cat lb.crt lb.key > lb-nochain.pem                    # TLS exercise: intermediate missing
[ -f lb-wrongname.pem ] || cat wrongname.crt int.crt wrongname.key > lb-wrongname.pem
[ -f lb-expired.pem ]   || cat expired.crt int.crt expired.key > lb-expired.pem
[ -f partner-chain.crt ] || cat partner.crt int.crt > partner-chain.crt
mkdir -p active
[ -f active/lb.pem ] || cp lb.pem active/lb.pem                                  # the one the LB serves now

rm -f ./*.csr ./*.srl
chmod 644 ./*.crt
chmod 640 ./*.pem active/*.pem ./*.key
chmod 755 active
if [ ${#made[@]} -gt 0 ]; then echo "pki: created ${made[*]}"; else echo "pki: already present"; fi
