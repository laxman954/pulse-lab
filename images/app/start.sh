#!/bin/sh
# Trust the lab's root CA (for the partner's certificate) in this JVM only, then start the API.
set -e
cp "$JAVA_HOME/lib/security/cacerts" /tmp/truststore
keytool -importcert -noprompt -alias pulse-lab-root -file /pki/root.crt \
        -keystore /tmp/truststore -storepass changeit >/dev/null 2>&1
exec java -Djavax.net.ssl.trustStore=/tmp/truststore -Djavax.net.ssl.trustStorePassword=changeit \
     ${JAVA_OPTS:-} -jar /srv/payment-api.jar
