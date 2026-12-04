#!/bin/sh
# Creates the database and the role of studio-core. Postgres runs this once,
# when its volume is new. For a volume that exists, run `make studio-db`:
# the script is safe to run again, and it sets the role's password to the
# one in secrets/postgres-studio.env.
set -eu

: "${STUDIO_DB_PASSWORD:?missing: run make keys}"

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v password="$STUDIO_DB_PASSWORD" <<'SQL'
SELECT 'CREATE ROLE studio LOGIN' WHERE NOT EXISTS (
  SELECT FROM pg_roles WHERE rolname = 'studio') \gexec
ALTER ROLE studio WITH LOGIN PASSWORD :'password';
SELECT 'CREATE DATABASE studio OWNER studio' WHERE NOT EXISTS (
  SELECT FROM pg_database WHERE datname = 'studio') \gexec
REVOKE ALL ON DATABASE studio FROM PUBLIC;
SQL
