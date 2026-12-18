#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Run this only with an isolated Compose project and synthetic data.
: "${COMPOSE_PROJECT_NAME:?Define un proyecto Compose temporal}"
: "${POSTGRES_PASSWORD:?Define una contraseña temporal de administración}"
: "${PARKING_APP_PASSWORD:?Define una contraseña temporal de aplicación}"
docker compose config --quiet
existing_containers="$(docker compose ps -aq)"
existing_volumes="$(docker volume ls -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT_NAME")"
if [[ -n "$existing_containers" || -n "$existing_volumes" ]]; then
  echo "ERROR: usa un proyecto Compose nuevo; no se tocarán los contenedores ni volúmenes existentes." >&2
  exit 1
fi

cleanup() {
  local result=$?
  if ((result != 0)); then
    docker compose ps --all
    docker compose logs --tail=80
  fi
  docker compose down --volumes
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

docker compose up --wait --wait-timeout 180 --no-build
docker compose ps
frontend_url="http://127.0.0.1:${FRONTEND_PORT:-4200}"
API_URL="$frontend_url" FRONTEND_URL="$frontend_url" ./scripts/smoke-test.sh

response_headers="$(curl -fsS --max-time 10 --dump-header - --output /dev/null "$frontend_url/neo/vehiculos")"
request_id="$(awk 'tolower($1) == "x-request-id:" { sub(/\r$/, "", $2); print $2 }' <<<"$response_headers")"
[[ "$request_id" =~ ^[0-9a-f]{32}$ ]]
docker compose logs --no-color backend | grep -F "request_id=$request_id" >/dev/null
docker compose logs --no-color frontend | grep -F "\"backend_request_id\":\"$request_id\"" >/dev/null

docker compose exec -T backend curl -fsS --max-time 5 http://127.0.0.1:8081/actuator/prometheus |
  awk '/^http_server_requests_seconds_count\{.*uri="\/neo\/vehiculos"/ { found=1 } END { exit !found }'
docker compose exec -T database sh -ec '
  PGPASSWORD="$PARKING_APP_PASSWORD" psql -X -At -v ON_ERROR_STOP=1 \
    --host 127.0.0.1 --username parking_app --dbname "$POSTGRES_DB" \
    --command "SELECT has_schema_privilege(current_user, '\''public'\'', '\''CREATE'\'')"
' | grep -qx f
./scripts/restore-drill.sh
