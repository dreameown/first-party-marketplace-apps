#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SELF_DIR}/.." && pwd)"
INSTALL_ROOT="${ROOT}"
REMOVE_APP_ROOT=0
REMOVE_MODEL_DATA=0
REMOVE_WORKSPACE_DATA=0
REMOVE_IMAGES=0
REMOVE_RUN_DIR=0

usage() {
  cat <<USAGE
usage: $0 [options]

Options:
  --install-root <path>    runtime install root (default: current package)
  --remove-app-root        remove the installed runtime directory after stopping service
  --remove-model-data      remove SenseNova-U1 model/runtime-source data
  --remove-workspace-data  remove SenseNova-U1 workspace outputs and runtime state
  --remove-images          remove the app-specific SenseNova-U1 runtime image
  --remove-run-dir         remove the runtime socket directory under /run/nas
  -h, --help               show this help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-root)
      INSTALL_ROOT="${2:-}"; shift 2 ;;
    --remove-app-root)
      REMOVE_APP_ROOT=1; shift ;;
    --remove-model-data)
      REMOVE_MODEL_DATA=1; shift ;;
    --remove-workspace-data)
      REMOVE_WORKSPACE_DATA=1; shift ;;
    --remove-images)
      REMOVE_IMAGES=1; shift ;;
    --remove-run-dir)
      REMOVE_RUN_DIR=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[sensenova-u1-app][error] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "[sensenova-u1-app][error] please run as root" >&2
  exit 1
fi

load_nas_env() {
  if [[ -f /etc/nas/nas.env ]]; then
    # shellcheck disable=SC1091
    source /etc/nas/nas.env
  fi
}

agent_home_dir() {
  local state_dir="${NAS_STATE_DIR:-/var/lib/nas}"
  printf '%s\n' "${NEXUSGEN_AGENT_HOME:-${state_dir}/agent-runtime}"
}

declared_runtime_image() {
  local manifest_path="${INSTALL_ROOT}/images/runtime-images.json"
  python3 - "${manifest_path}" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as handle:
    data = json.load(handle)
for item in data.get("images") or []:
    if item.get("id") == "nas-ai-sensenova-u1-runtime":
        image = str(item.get("image") or "").strip()
        if image:
            print(image)
            raise SystemExit(0)
raise SystemExit("runtime image declaration is missing")
PY
}

deactivate_skill() {
  local target_skill_dir
  target_skill_dir="$(agent_home_dir)/skills/media/sensenova-u1-nas"
  rm -rf "${target_skill_dir}"
}

resolve_runtime_paths() {
  local host_mount_root="${NAS_WEED_MOUNT_HOST:-}"
  local models_host_dir="${NAS_AI_MODEL_ROOT_HOST:-${NAS_AI_MODEL_DIR:-}}"
  local docker_workspace_root="${NAS_DOCKER_WORKSPACE_ROOT:-}"
  local workspace_host_dir="${NAS_AI_WORKSPACE_ROOT_HOST:-}"
  local state_root="${NAS_STATE_DIR:-/var/lib/nas}/apps/sensenova-u1-runtime"
  if [[ -z "${models_host_dir}" && -n "${host_mount_root}" && -n "${NAS_AI_MODELS_REL:-}" ]]; then
    models_host_dir="${host_mount_root}/${NAS_AI_MODELS_REL}"
  fi
  if [[ -n "${docker_workspace_root}" ]]; then
    workspace_host_dir="${docker_workspace_root}/system/sensenova-u1"
  elif [[ -z "${workspace_host_dir}" && -n "${host_mount_root}" && -n "${NAS_AI_WORKSPACE_REL:-}" ]]; then
    workspace_host_dir="${host_mount_root}/${NAS_AI_WORKSPACE_REL}"
  fi
  if [[ -n "${models_host_dir}" ]]; then
    export SENSENOVA_U1_MODEL_ROOT_HOST="${models_host_dir}/system/sensenova-u1"
  fi
  if [[ -n "${workspace_host_dir}" ]]; then
    export SENSENOVA_U1_WORKSPACE_HOST="${workspace_host_dir}/gpu"
  fi
  export SENSENOVA_U1_STATE_HOST="${state_root}"
  export SENSENOVA_U1_IMAGE="$(declared_runtime_image)"
}

remove_if_under_known_root() {
  local target="$1"
  local parent="$2"
  [[ -n "${target}" && -n "${parent}" ]] || return 0
  local resolved_target resolved_parent
  resolved_target="$(realpath -m "${target}")"
  resolved_parent="$(realpath -m "${parent}")"
  if [[ "${resolved_target}" == "${resolved_parent}" || "${resolved_target}" == "${resolved_parent}/"* ]]; then
    rm -rf "${resolved_target}"
  else
    echo "[sensenova-u1-app][warn] skip unsafe cleanup target: ${target}" >&2
  fi
}

if [[ -x "${INSTALL_ROOT}/scripts/install-systemd.sh" ]]; then
  SENSENOVA_U1_INSTALL_ROOT="${INSTALL_ROOT}" "${INSTALL_ROOT}/scripts/install-systemd.sh" uninstall
fi
if [[ -x "${INSTALL_ROOT}/scripts/stop-runtime.sh" ]]; then
  "${INSTALL_ROOT}/scripts/stop-runtime.sh" || true
fi
load_nas_env
resolve_runtime_paths || true
deactivate_skill

if [[ "${REMOVE_IMAGES}" -eq 1 && -n "${SENSENOVA_U1_IMAGE:-}" ]]; then
  docker image rm "${SENSENOVA_U1_IMAGE}" 2>/dev/null || true
fi

if [[ "${REMOVE_MODEL_DATA}" -eq 1 && -n "${SENSENOVA_U1_MODEL_ROOT_HOST:-}" ]]; then
  local_models_parent="$(dirname "${SENSENOVA_U1_MODEL_ROOT_HOST}")"
  remove_if_under_known_root "${SENSENOVA_U1_MODEL_ROOT_HOST}" "${local_models_parent}"
fi

if [[ "${REMOVE_WORKSPACE_DATA}" -eq 1 && -n "${SENSENOVA_U1_WORKSPACE_HOST:-}" ]]; then
  local_workspace_parent="$(dirname "${SENSENOVA_U1_WORKSPACE_HOST}")"
  remove_if_under_known_root "${SENSENOVA_U1_WORKSPACE_HOST}" "${local_workspace_parent}"
fi

if [[ "${REMOVE_WORKSPACE_DATA}" -eq 1 && -n "${SENSENOVA_U1_STATE_HOST:-}" ]]; then
  local_state_parent="$(dirname "${SENSENOVA_U1_STATE_HOST}")"
  remove_if_under_known_root "${SENSENOVA_U1_STATE_HOST}" "${local_state_parent}"
fi

if [[ "${REMOVE_RUN_DIR}" -eq 1 ]]; then
  rm -rf /run/nas/sensenova-u1
fi

mkdir -p /var/lib/nas/app-installers/sensenova-u1-runtime
updated_at="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
cat >/var/lib/nas/app-installers/sensenova-u1-runtime/install-state.json <<JSON
{
  "schema_version": 1,
  "component_id": "ai.sensenova-u1",
  "install_status": 0,
  "reason": 0,
  "phase": 8,
  "progress_percent": 100,
  "detail_code": 0,
  "updated_at": "${updated_at}",
  "install_root": "${INSTALL_ROOT}"
}
JSON

if [[ "${REMOVE_APP_ROOT}" -eq 1 ]]; then
  rm -rf "${INSTALL_ROOT}"
fi

echo "[sensenova-u1-app] uninstalled"
