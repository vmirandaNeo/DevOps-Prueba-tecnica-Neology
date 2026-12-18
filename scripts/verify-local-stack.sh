#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
verify_tmp_dir="$(mktemp -d)"
backend_pid=""
frontend_pid=""

cleanup() {
  local pid attempt running
  for pid in "$frontend_pid" "$backend_pid"; do
    [[ -n "$pid" ]] || continue
    kill "$pid" 2>/dev/null || true
  done
  for ((attempt=0; attempt<25; attempt++)); do
    running=false
    for pid in "$frontend_pid" "$backend_pid"; do
      if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then running=true; fi
    done
    [[ "$running" == true ]] || break
    sleep 1
  done
  for pid in "$frontend_pid" "$backend_pid"; do
    [[ -n "$pid" ]] || continue
    if kill -0 "$pid" 2>/dev/null; then
      echo "AVISO: cierre forzado del proceso temporal $pid." >&2
      kill -KILL "$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true
  done
  rm -f -- "$verify_tmp_dir/backend.log" "$verify_tmp_dir/frontend.log"
  rmdir -- "$verify_tmp_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

for command_name in java mvn node npm curl jq openssl; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "ERROR: no se encontró '$command_name' en PATH." >&2
    exit 1
  fi
done

for port in 8080 4200; do
  if (: <"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
    echo "ERROR: el puerto $port ya está ocupado." >&2
    exit 1
  fi
done

echo "[1/5] Preparando frontend y backend..."
(
  cd "$project_dir/frontend"
  npm ci --no-audit --no-fund
)
(
  cd "$project_dir/backend"
  mvn --batch-mode --no-transfer-progress package
)

echo "[2/5] Iniciando backend con H2..."
(
  cd "$project_dir/backend"
  exec java -jar target/parking-api-1.0.0.jar
) >"$verify_tmp_dir/backend.log" 2>&1 &
backend_pid="$!"

for attempt in {1..90}; do
  if curl --fail --silent http://localhost:8080/actuator/health | grep -q '"status":"UP"'; then
    break
  fi
  if ! kill -0 "$backend_pid" 2>/dev/null; then
    echo "ERROR: el backend terminó antes de estar disponible." >&2
    sed -n '1,240p' "$verify_tmp_dir/backend.log" >&2
    exit 1
  fi
  if [[ "$attempt" -eq 90 ]]; then
    echo "ERROR: el backend no estuvo disponible dentro del tiempo esperado." >&2
    sed -n '1,240p' "$verify_tmp_dir/backend.log" >&2
    exit 1
  fi
  sleep 1
done

echo "[3/5] Iniciando frontend..."
(
  cd "$project_dir/frontend"
  exec ./node_modules/.bin/ng serve --proxy-config proxy.conf.json --host 127.0.0.1
) >"$verify_tmp_dir/frontend.log" 2>&1 &
frontend_pid="$!"

for attempt in {1..90}; do
  if curl --fail --silent http://localhost:4200 | grep -q '<app-root'; then
    break
  fi
  if ! kill -0 "$frontend_pid" 2>/dev/null; then
    echo "ERROR: el frontend terminó antes de estar disponible." >&2
    sed -n '1,240p' "$verify_tmp_dir/frontend.log" >&2
    exit 1
  fi
  if [[ "$attempt" -eq 90 ]]; then
    echo "ERROR: el frontend no estuvo disponible dentro del tiempo esperado." >&2
    sed -n '1,240p' "$verify_tmp_dir/frontend.log" >&2
    exit 1
  fi
  sleep 1
done

echo "[4/5] Ejecutando prueba funcional..."
API_URL=http://127.0.0.1:4200 FRONTEND_URL=http://127.0.0.1:4200 "$project_dir/scripts/smoke-test.sh"

echo "[5/5] Resultado..."
echo "STACK LOCAL CORRECTO: Spring Boot, H2 y Angular funcionaron de manera integrada."
