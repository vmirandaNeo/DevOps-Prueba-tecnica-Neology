#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

scanner=aquasec/trivy:0.69.3@sha256:bcc376de8d77cfe086a917230e818dc9f8528e3c852f7b1aff648949b6258d1c
workspace="$(mktemp -d)"
cleanup() {
  rm -f -- "$workspace/backend.tar" "$workspace/frontend.tar" "$workspace/postgres.tar"
  rmdir -- "$workspace"
}
trap cleanup EXIT
reports="${SCAN_REPORT_DIR:-$PWD/scan-reports}"
mkdir -p "$reports"
reports="$(cd "$reports" && pwd)"

run_scan() {
  docker run --rm --network none \
    --mount "type=bind,src=$workspace,dst=/images,readonly" \
    --mount "type=bind,src=$reports,dst=/reports" \
    --mount "type=bind,src=$PWD,dst=/src,readonly" \
    --volume parking-trivy-cache:/root/.cache/trivy \
    "$scanner" "$@"
}

docker run --rm --volume parking-trivy-cache:/root/.cache/trivy "$scanner" image --no-progress --download-db-only
docker run --rm --volume parking-trivy-cache:/root/.cache/trivy "$scanner" image --no-progress --download-java-db-only

result=0
for service in backend frontend postgres; do
  if [[ "$service" == postgres ]]; then
    image=postgres:16-alpine@sha256:e7642ac3e515e24afb33f63eb6a21f3326e4c0ae6110129f5ef206ee48502c93
    docker pull "$image"
  else
    image="parking-${service}:${IMAGE_TAG:-local}"
  fi
  docker save --output "$workspace/$service.tar" "$image"
  run_scan image --scanners vuln --offline-scan --skip-db-update --skip-java-db-update --severity HIGH,CRITICAL \
    --exit-code 1 --format json --output "/reports/$service.json" --input "/images/$service.tar" || result=1
  rm -f -- "$workspace/$service.tar"
done

run_scan fs --scanners secret --skip-dirs .git,.github/modernize,infra/.terraform,scan-reports \
  --exit-code 1 --format table /src || result=1
run_scan fs --scanners vuln --offline-scan --skip-db-update --skip-java-db-update \
  --include-dev-deps --severity HIGH,CRITICAL --exit-code 1 --format json \
  --output /reports/angular-lockfile.json /src/frontend/package-lock.json || result=1
run_scan config --skip-check-update --format json --output /reports/terraform.json /src/infra || result=1
exit "$result"
