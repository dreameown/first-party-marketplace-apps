#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCK_FILE="${SENSENOVA_U1_START_LOCK_FILE:-/tmp/nas-sensenova-u1-runtime.start.lock}"

exec 9>"${LOCK_FILE}"
if ! flock -w "${SENSENOVA_U1_START_LOCK_WAIT_S:-900}" 9; then
  echo "[sensenova-u1] another start process is still running" >&2
  exit 1
fi

# shellcheck source=sensenova-runtime-common.sh
source "${ROOT}/scripts/sensenova-runtime-common.sh"

sensenova_prepare_compose_env
sensenova_detect_dri_gid SENSENOVA_U1_DRI_CARD_GID 'card*' 44
sensenova_detect_dri_gid SENSENOVA_U1_DRI_RENDER_GID 'renderD*' 992
sensenova_write_runtime_config
sensenova_unpack_downloaded_archives

if ! sensenova_model_assets_ready; then
  sensenova_write_model_status 0 "required SenseNova-U1 model/runtime assets are missing"
  sensenova_prepare_missing_assets
  sensenova_warn "model assets are missing; wrote ${SENSENOVA_U1_STATE_HOST}/model-download-request.json"
  exit 20
fi

sensenova_write_model_status 3 "ready"
sensenova_export_compose_env

sensenova_docker_login_registry
"${ROOT}/scripts/prepare-runtime-images.sh"

docker compose -p nas-sensenova-u1 -f "${ROOT}/docker-compose.yml" up -d --force-recreate --no-deps sensenova-u1-runtime
sensenova_wait_runtime_health_contract "/run/nas/sensenova-u1/runtime.sock" 120
sensenova_log "runtime started"
