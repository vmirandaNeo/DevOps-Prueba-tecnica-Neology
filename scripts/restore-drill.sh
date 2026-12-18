#!/usr/bin/env bash
set -euo pipefail
umask 077

cd "$(dirname "${BASH_SOURCE[0]}")/.."
dump="$(mktemp)"
restored_db="parking_restore_$(openssl rand -hex 6)"
created=false

db_tool() {
  docker compose exec -T database sh -ec '
    tool=$1
    shift
    exec "$tool" --username "$POSTGRES_USER" "$@"
  ' parking "$@"
}

cleanup() {
  local result=$?
  rm -f -- "$dump"
  if [[ "$created" == true ]] && ! db_tool dropdb --if-exists "$restored_db"; then
    echo "ERROR: no se pudo eliminar la base temporal $restored_db" >&2
    exit 1
  fi
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

source_db="$(docker compose exec -T database printenv POSTGRES_DB)"
db_tool pg_dump --format=custom --dbname "$source_db" > "$dump"
db_tool createdb --template template0 "$restored_db"
created=true
db_tool pg_restore --exit-on-error --single-transaction --dbname "$restored_db" < "$dump"

fingerprint() {
  db_tool psql -X -qAt -v ON_ERROR_STOP=1 --dbname "$1" <<'SQL' | openssl dgst -sha256
SET TIME ZONE 'UTC';
COPY (SELECT * FROM public.vehicles ORDER BY plate) TO STDOUT;
COPY (SELECT * FROM public.parking_stays ORDER BY id) TO STDOUT;
SELECT last_value, is_called FROM public.parking_stays_id_seq;
SQL
}

original="$(fingerprint "$source_db")"
recovered="$(fingerprint "$restored_db")"
[[ "$original" == "$recovered" ]] || {
  echo "ERROR: la restauración no coincide. Ejecutar sin escrituras concurrentes." >&2
  exit 1
}
echo "RESTORE CORRECTO: vehículos, estancias y secuencia coinciden."
