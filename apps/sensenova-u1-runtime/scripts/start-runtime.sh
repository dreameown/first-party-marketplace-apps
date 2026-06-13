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

sensenova_apply_nas_config
sensenova_apply_source_defaults
sensenova_resolve_paths
sensenova_detect_dri_gid SENSENOVA_U1_DRI_CARD_GID 'card*' 44
sensenova_detect_dri_gid SENSENOVA_U1_DRI_RENDER_GID 'renderD*' 992
sensenova_write_runtime_config
sensenova_unpack_downloaded_archives

if ! sensenova_model_assets_ready; then
  sensenova_write_model_status 0 "required SenseNova-U1 model/runtime assets are missing"
  sensenova_prepare_missing_assets
  sensenova_warn "model assets are missing; wrote ${SENSENOVA_U1_WORKSPACE_HOST}/state/model-download-request.json"
  exit 20
fi

sensenova_write_model_status 3 "ready"
export SENSENOVA_U1_CONFIG_HOST
export SENSENOVA_U1_MODEL_ROOT_HOST
export SENSENOVA_U1_WORKSPACE_HOST
export SENSENOVA_U1_SOURCE_HOST
export SENSENOVA_U1_IMAGE
export SENSENOVA_U1_DRI_CARD_GID
export SENSENOVA_U1_DRI_RENDER_GID
export NAS_AI_TORCH_ROCM_IMAGE
export SENSENOVA_U1_DOCKER_IMAGE_PREFIX
export SENSENOVA_U1_ROCM_RUNTIME_IMAGE
export SENSENOVA_U1_GO_BUILD_IMAGE
export SENSENOVA_U1_PIP_INDEX_URL
export SENSENOVA_U1_TORCH_ROCM_INDEX_URL

sensenova_docker_login_registry
"${ROOT}/scripts/prepare-runtime-images.sh"

docker compose -p nas-sensenova-u1 -f "${ROOT}/docker-compose.yml" up -d sensenova-u1-runtime
sensenova_log "runtime started"
