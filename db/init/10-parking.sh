#!/usr/bin/env bash
set -euo pipefail

psql --no-psqlrc --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  --set=ON_ERROR_STOP=1 --single-transaction \
  --file=- --file=/parking-sql/001_schema.sql --file=/parking-sql/grants.sql <<'SQL'
\getenv app_password PARKING_APP_PASSWORD
CREATE ROLE parking_app LOGIN PASSWORD :'app_password';
SQL
