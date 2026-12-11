# The "mobile app": a one-file Java 21 client (compiled at build time, runs on the JRE).
FROM eclipse-temurin:21-jdk-noble@sha256:43151467884a80872f6b3683c08969a8d07188ce3d0c357da52bb7e931c350c1 AS build
COPY Client.java /src/Client.java
RUN javac -d /out /src/Client.java

FROM eclipse-temurin:21-jre-noble@sha256:d8c4be3c3bfbb003cf84ce7ad32dd73533cee8f21bd8a0a1f9a38eaddcdfd443
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 && rm -rf /var/lib/apt/lists/*
COPY --from=build /out /srv/jclient
COPY jclient /usr/local/bin/jclient
COPY start.sh /srv/start.sh
