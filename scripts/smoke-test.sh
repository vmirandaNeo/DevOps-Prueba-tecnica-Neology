#!/usr/bin/env bash
set -euo pipefail

frontend_url="${FRONTEND_URL:-http://127.0.0.1:4200}"
api_url="${API_URL:-$frontend_url}"
headers="$(mktemp)"
trap 'rm -f -- "$headers"' EXIT
plate="$(openssl rand -hex 5 | tr '[:lower:]' '[:upper:]')"

http() {
  curl --fail --silent --show-error --connect-timeout 3 --max-time 10 "$@"
}

post_json() {
  local path="$1"
  local body="$2"
  http \
    -X POST "$api_url$path" \
    -H 'Content-Type: application/json' \
    --data "$body"
}

echo "[1/6] Verificando frontend y salud del backend..."
frontend_body="$(http "$frontend_url/")"
grep -q '<app-root' <<<"$frontend_body"
http "$api_url/actuator/health" | jq -e '.status == "UP"' >/dev/null

echo "[2/6] Registrando residente $plate..."
post_json "/neo/vehiculos/residentes" "{\"placa\":\"$plate\"}" |
  jq -e --arg plate "$plate" '.placa == $plate and .tipo == "RESIDENTE"' >/dev/null

echo "[3/6] Registrando entrada..."
post_json "/neo/estancias/entrada" "{\"placa\":\"$plate\"}" >/dev/null
http "$api_url/neo/vehiculos" |
  jq -e --arg plate "$plate" 'any(.[]; .placa == $plate and .estanciaAbierta)' >/dev/null

echo "[4/6] Registrando salida..."
post_json "/neo/estancias/salida" "{\"placa\":\"$plate\"}" >/dev/null
http "$api_url/neo/vehiculos" |
  jq -e --arg plate "$plate" 'any(.[]; .placa == $plate and .estanciaAbierta == false)' >/dev/null

echo "[5/6] Verificando reporte de residentes..."
http --dump-header "$headers" "$api_url/neo/residentes/pagos" |
  jq -e --arg plate "$plate" 'any(.[]; .placa == $plate and .minutosAcumulados >= 1 and .importe >= 0.05)' >/dev/null

echo "[6/6] Verificando correlación y privacidad de métricas..."
grep -Eiq '^X-Request-ID: [0-9a-f-]{32,36}[[:space:]]*$' "$headers"
status="$(curl --silent --show-error --max-time 10 --output /dev/null \
  --write-out '%{http_code}' "$frontend_url/actuator/prometheus")"
[[ "$status" == 404 ]] || { echo "ERROR: se esperaba 404 para métricas, recibido $status" >&2; exit 1; }

echo "SMOKE TEST CORRECTO para la placa $plate."
