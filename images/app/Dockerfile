# Our payment API: Java 21 + Spring Boot 3 + HikariCP + PostgreSQL JDBC.
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -q -B dependency:go-offline
COPY src ./src
RUN mvn -q -B -DskipTests package

FROM eclipse-temurin:21-jre-noble
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 curl \
    && rm -rf /var/lib/apt/lists/* && useradd --system --uid 10001 --create-home app
COPY --from=build /src/target/payment-api.jar /srv/payment-api.jar
COPY start.sh /srv/start.sh
