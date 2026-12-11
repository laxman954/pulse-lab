#!/bin/sh
# First start only: the app's role and the payments table (synthetic data only).
set -e
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<SQL
CREATE ROLE app LOGIN PASSWORD '${APP_DB_PASSWORD}';
CREATE TABLE payments (
    id               uuid PRIMARY KEY,
    idempotency_key  text NOT NULL UNIQUE,
    amount_minor     bigint NOT NULL CHECK (amount_minor > 0),
    currency         char(3) NOT NULL,
    status           text NOT NULL,
    partner_ref      text,
    created_at       timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE ON payments TO app;
SQL
