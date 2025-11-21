FROM apache/age:release_PG16_1.6.0

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates curl gnupg postgresql-common && \
    /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y && \
    apt-get update && \
    apt-get install -y --no-install-recommends postgresql-16-pgvector postgresql-contrib && \
    rm -rf /var/lib/apt/lists/*

COPY docker/ /docker-entrypoint-initdb.d/