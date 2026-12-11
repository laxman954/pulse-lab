# The "mobile app": a one-file Java 21 client (compiled at build time, runs on the JRE).
FROM eclipse-temurin:21-jdk-noble AS build
COPY Client.java /src/Client.java
RUN javac -d /out /src/Client.java

FROM eclipse-temurin:21-jre-noble
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 && rm -rf /var/lib/apt/lists/*
COPY --from=build /out /srv/jclient
COPY jclient /usr/local/bin/jclient
COPY start.sh /srv/start.sh
