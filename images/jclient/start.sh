#!/bin/sh
# Trust the lab's root CA in this JVM (like a phone's trust store), then idle.
set -e
cp "$JAVA_HOME/lib/security/cacerts" /tmp/truststore
keytool -importcert -noprompt -alias pulse-lab-root -file /pki/root.crt -keystore /tmp/truststore -storepass changeit >/dev/null 2>&1
exec sleep infinity
