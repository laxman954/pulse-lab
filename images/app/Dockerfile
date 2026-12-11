# Our payment API: Java 21 + Spring Boot 3 + HikariCP + PostgreSQL JDBC.
FROM maven:3.9-eclipse-temurin-21@sha256:99e61abcff91a9b1333463bd8451fb18495d6eba9250ac66a338b518f8278320 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -q -B dependency:go-offline
COPY src ./src
RUN mvn -q -B -DskipTests package

FROM eclipse-temurin:21-jre-noble@sha256:d8c4be3c3bfbb003cf84ce7ad32dd73533cee8f21bd8a0a1f9a38eaddcdfd443
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 curl \
    && rm -rf /var/lib/apt/lists/* && useradd --system --uid 10001 --create-home app
COPY --from=build /src/target/payment-api.jar /srv/payment-api.jar
COPY start.sh /srv/start.sh
# OpenTelemetry Java agent: traces for HTTP in/out and JDBC without tracing code in the app (pinned version)
ADD https://repo1.maven.org/maven2/io/opentelemetry/javaagent/opentelemetry-javaagent/2.34.0/opentelemetry-javaagent-2.34.0.jar /srv/otel-javaagent.jar
# verify the download (sha256 of opentelemetry-javaagent-2.34.0.jar; its sha1 matches Maven Central's published .sha1)
RUN echo "da44154cea128257779c8a782b9651fd7c0c6aa177cd3810f9a867ac8509555d  /srv/otel-javaagent.jar" | sha256sum -c - \
    && chmod 644 /srv/otel-javaagent.jar
