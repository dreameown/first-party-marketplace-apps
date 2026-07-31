#!/usr/bin/env bash
# shellcheck shell=bash

SENSENOVA_U1_APP_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

sensenova_log() { echo "[sensenova-u1] $*"; }
sensenova_warn() { echo "[sensenova-u1][warn] $*" >&2; }
sensenova_die() { echo "[sensenova-u1][error] $*" >&2; exit 1; }

sensenova_docker_login_registry() {
  local registry="${NAS_SENSENOVA_U1_REGISTRY_HOST:-di.nexusgen.net}"
  if sensenova_declared_images_available_locally; then
    return 0
  fi
  local first_declared_image
  first_declared_image="$(sensenova_first_declared_image)"
  source "${SENSENOVA_U1_APP_ROOT}/scripts/nas-docker-registry-auth.sh"
  nas_docker_registry_login \
    "${registry}" \
    "${NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-di.nexusgen.net/nexusgen-proxy/sensenova}/${first_declared_image}" \
    "NAS_SENSENOVA_U1"
}

sensenova_first_declared_image() {
  local manifest_path="${SENSENOVA_U1_APP_ROOT}/images/runtime-images.json"
  python3 - "${manifest_path}" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as handle:
    data = json.load(handle)
for item in data.get("images") or []:
    image = str(item.get("image") or "").strip()
    if image:
        print(image)
        raise SystemExit(0)
raise SystemExit("runtime image manifest does not declare any image")
PY
}

sensenova_declared_images_available_locally() {
  local manifest_path="${SENSENOVA_U1_APP_ROOT}/images/runtime-images.json"
  local images=()
  mapfile -t images < <(python3 - "${manifest_path}" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as handle:
    data = json.load(handle)
for item in data.get("images") or []:
    image = str(item.get("image") or "").strip()
    if image:
        print(image)
PY
)
  local image
  for image in "${images[@]}"; do
    docker image inspect "${image}" >/dev/null 2>&1 || return 1
  done
  [[ "${#images[@]}" -gt 0 ]]
}

sensenova_declared_runtime_image() {
  local manifest_path="${SENSENOVA_U1_APP_ROOT}/images/runtime-images.json"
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

sensenova_read_nas_config_exports() {
  local config_socket="${NAS_CONFIG_SOCKET:-${NAS_RUN_DIR:-/run/nas}/nas-config.sock}"
  if [[ ! -S "${config_socket}" ]]; then
    sensenova_die "nas-config socket not found: ${config_socket}"
  fi
  python3 - "${config_socket}" <<'PY'
import http.client
import json
import shlex
import socket
import sys
import urllib.parse

sock_path = sys.argv[1]

class UnixHTTPConnection(http.client.HTTPConnection):
    def __init__(self, unix_path, timeout=8):
        super().__init__("unix", timeout=timeout)
        self.unix_path = unix_path

    def connect(self):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(self.timeout)
        s.connect(self.unix_path)
        self.sock = s

def get_json(path):
    conn = UnixHTTPConnection(sock_path)
    conn.request("GET", path)
    resp = conn.getresponse()
    body = resp.read()
    if resp.status != 200:
        raise RuntimeError(f"{path} returned HTTP {resp.status}: {body[:200]!r}")
    return json.loads(body.decode("utf-8"))

def get_config_key(key):
    try:
        payload = get_json("/v1/config/" + urllib.parse.quote(key, safe=""))
    except Exception:
        return None
    if isinstance(payload, dict):
        return payload.get("value")
    return None

keys = [
    "NAS_RUN_DIR",
    "NAS_WEED_MOUNT_HOST",
    "NAS_AI_MODEL_DIR",
    "NAS_AI_MODELS_REL",
    "NAS_AI_MODEL_ROOT_HOST",
    "NAS_AI_WORKSPACE_REL",
    "NAS_AI_WORKSPACE_ROOT_HOST",
    "NAS_DOCKER_WORKSPACE_ROOT",
    "NAS_STATE_DIR",
    "NAS_SERVICE_REGISTRY_SOCKET",
    "NAS_DOWNLOAD_MANAGER_URL",
    "NAS_DOWNLOAD_MANAGER_TOKEN",
    "NAS_SOURCE_PROFILE",
    "NAS_SENSENOVA_U1_REGISTRY_HOST",
    "NAS_SENSENOVA_U1_REGISTRY_USERNAME",
    "NAS_SENSENOVA_U1_REGISTRY_PASSWORD",
    "NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX",
    "NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX",
    "NAS_SENSENOVA_U1_ALLOW_IMAGE_PULL",
    "NAS_SENSENOVA_U1_ALLOW_IMAGE_BUILD",
    "NAS_SENSENOVA_U1_MODEL_FORMAT",
    "NAS_SENSENOVA_U1_GPU_DTYPE",
    "NAS_SENSENOVA_U1_HF_ENDPOINT",
    "NAS_SENSENOVA_U1_GGUF_REPO",
    "NAS_SENSENOVA_U1_GGUF_REVISION",
    "NAS_SENSENOVA_U1_GGUF_FILENAME",
    "NAS_SENSENOVA_U1_BASE_REPO",
    "NAS_SENSENOVA_U1_BASE_REVISION",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_CN_URL",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_GLOBAL_URL",
    "NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE",
    "NAS_SENSENOVA_U1_GO_BUILD_IMAGE",
    "NAS_SENSENOVA_U1_PIP_INDEX_URL",
    "NAS_SENSENOVA_U1_TORCH_WHEEL_URL",
    "NAS_SENSENOVA_U1_TORCHVISION_WHEEL_URL",
    "NAS_SENSENOVA_U1_TRITON_WHEEL_URL",
    "NAS_SENSENOVA_U1_GGUF_SOURCE_URL",
    "NAS_SENSENOVA_U1_GGUF_SHA256",
    "NAS_SENSENOVA_U1_BASE_SOURCE_URL",
    "NAS_SENSENOVA_U1_BASE_SHA256",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_SHA256",
]
data = {}
try:
    payload = get_json("/v1/config")
    if isinstance(payload, dict):
        data.update(payload)
except Exception:
    pass
for key in keys:
    value = get_config_key(key)
    if value is not None:
        data[key] = value
for key in keys:
    if key not in data:
        continue
    value = data[key]
    if isinstance(value, bool):
        text = "true" if value else "false"
    elif isinstance(value, (int, float)):
        text = str(value)
    elif isinstance(value, str):
        text = value
    else:
        continue
    print(f"export {key}={shlex.quote(text)}")
PY
}

sensenova_apply_nas_config() {
  local exports
  if ! exports="$(sensenova_read_nas_config_exports)"; then
    return 1
  fi
  if [[ -n "${exports}" ]]; then
    eval "${exports}"
  fi
}

sensenova_normalize_source_profile() {
  local profile="${NAS_SOURCE_PROFILE:-${SOURCE_PROFILE:-cn}}"
  case "${profile}" in
    cn|china|domestic)
      printf 'cn\n'
      ;;
    global|overseas|official)
      printf 'global\n'
      ;;
    *)
      printf 'cn\n'
      ;;
  esac
}

sensenova_validate_locked_model_contract() {
  case "${NAS_SENSENOVA_U1_GGUF_SOURCE_URL:-}" in
    *"/resolve/main/"*|*"/resolve/master/"*)
      sensenova_die "NAS_SENSENOVA_U1_GGUF_SOURCE_URL must not use a floating branch"
      ;;
  esac
  case "${NAS_SENSENOVA_U1_BASE_SOURCE_URL:-}" in
    *"revision=main"*|*"revision=master"*|*"revision=latest"*|*"revision=HEAD"*)
      sensenova_die "NAS_SENSENOVA_U1_BASE_SOURCE_URL must not use a floating revision"
      ;;
  esac
  case "${NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL:-}" in
    *"/refs/heads/"*|*"main.tar.gz"|*"master.tar.gz")
      sensenova_die "NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL must point to a pinned source archive"
      ;;
  esac
}

sensenova_model_format() {
  case "${NAS_SENSENOVA_U1_MODEL_FORMAT:-2}" in
    1|direct|direct-gpu)
      printf '1\n'
      ;;
    2|gguf|gguf-rocm)
      printf '2\n'
      ;;
    *)
      sensenova_die "NAS_SENSENOVA_U1_MODEL_FORMAT must be 1 (direct) or 2 (gguf)"
      ;;
  esac
}

sensenova_apply_source_defaults() {
  local profile
  profile="$(sensenova_normalize_source_profile)"
  export NAS_SOURCE_PROFILE="${profile}"

  if [[ -z "${NAS_SENSENOVA_U1_HF_ENDPOINT:-}" ]]; then
    if [[ "${profile}" == "cn" ]]; then
      export NAS_SENSENOVA_U1_HF_ENDPOINT="https://hf-mirror.com"
    else
      export NAS_SENSENOVA_U1_HF_ENDPOINT="https://huggingface.co"
    fi
  fi

  if [[ -z "${NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL:-}" ]]; then
    if [[ "${profile}" == "cn" && -n "${NAS_SENSENOVA_U1_RUNTIME_SOURCE_CN_URL:-}" ]]; then
      export NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL="${NAS_SENSENOVA_U1_RUNTIME_SOURCE_CN_URL}"
    elif [[ "${profile}" != "cn" && -n "${NAS_SENSENOVA_U1_RUNTIME_SOURCE_GLOBAL_URL:-}" ]]; then
      export NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL="${NAS_SENSENOVA_U1_RUNTIME_SOURCE_GLOBAL_URL}"
    fi
  fi
  sensenova_validate_locked_model_contract

  if [[ "${profile}" == "cn" ]]; then
    export NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX="${NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-di.nexusgen.net/nexusgen-proxy/sensenova}"
    export NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX="${NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-di.nexusgen.net/nexusgen-proxy/dockerhub}"
    export NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-di.nexusgen.net/nexusgen-proxy/dockerhub/rocm/dev-ubuntu-24.04:7.2.1}"
    export NAS_SENSENOVA_U1_GO_BUILD_IMAGE="${NAS_SENSENOVA_U1_GO_BUILD_IMAGE:-di.nexusgen.net/nexusgen-proxy/dockerhub/library/golang:1.24-bookworm}"
    export NAS_SENSENOVA_U1_PIP_INDEX_URL="${NAS_SENSENOVA_U1_PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"
    export NAS_SENSENOVA_U1_TORCH_WHEEL_URL="${NAS_SENSENOVA_U1_TORCH_WHEEL_URL:-https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/torch-2.9.1%2Brocm7.2.1.lw.gitff65f5bc-cp312-cp312-linux_x86_64.whl}"
    export NAS_SENSENOVA_U1_TORCHVISION_WHEEL_URL="${NAS_SENSENOVA_U1_TORCHVISION_WHEEL_URL:-https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/torchvision-0.24.0%2Brocm7.2.1.gitb919bd0c-cp312-cp312-linux_x86_64.whl}"
    export NAS_SENSENOVA_U1_TRITON_WHEEL_URL="${NAS_SENSENOVA_U1_TRITON_WHEEL_URL:-https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/triton-3.5.1%2Brocm7.2.1.gita272dfa8-cp312-cp312-linux_x86_64.whl}"
  else
    export NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-rocm/dev-ubuntu-24.04:7.2.1}"
    export NAS_SENSENOVA_U1_GO_BUILD_IMAGE="${NAS_SENSENOVA_U1_GO_BUILD_IMAGE:-golang:1.24-bookworm}"
    export NAS_SENSENOVA_U1_PIP_INDEX_URL="${NAS_SENSENOVA_U1_PIP_INDEX_URL:-https://pypi.org/simple}"
    export NAS_SENSENOVA_U1_TORCH_WHEEL_URL="${NAS_SENSENOVA_U1_TORCH_WHEEL_URL:-https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/torch-2.9.1%2Brocm7.2.1.lw.gitff65f5bc-cp312-cp312-linux_x86_64.whl}"
    export NAS_SENSENOVA_U1_TORCHVISION_WHEEL_URL="${NAS_SENSENOVA_U1_TORCHVISION_WHEEL_URL:-https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/torchvision-0.24.0%2Brocm7.2.1.gitb919bd0c-cp312-cp312-linux_x86_64.whl}"
    export NAS_SENSENOVA_U1_TRITON_WHEEL_URL="${NAS_SENSENOVA_U1_TRITON_WHEEL_URL:-https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/triton-3.5.1%2Brocm7.2.1.gita272dfa8-cp312-cp312-linux_x86_64.whl}"
  fi
}

sensenova_resolve_paths() {
  local host_mount_root="${NAS_WEED_MOUNT_HOST:-}"
  local models_host_dir="${NAS_AI_MODEL_ROOT_HOST:-${NAS_AI_MODEL_DIR:-}}"
  local docker_workspace_root="${NAS_DOCKER_WORKSPACE_ROOT:-${NAS_STATE_DIR:-/var/lib/nas}/workspaces}"
  local workspace_host_dir=""
  local state_root="${NAS_STATE_DIR:-/var/lib/nas}/apps/sensenova-u1-runtime"
  if [[ -z "${models_host_dir}" ]]; then
    [[ -n "${host_mount_root}" ]] || sensenova_die "NAS_WEED_MOUNT_HOST is required when NAS_AI_MODEL_ROOT_HOST is absent"
    [[ -n "${NAS_AI_MODELS_REL:-}" ]] || sensenova_die "NAS_AI_MODELS_REL is required when NAS_AI_MODEL_ROOT_HOST is absent"
    models_host_dir="${host_mount_root}/${NAS_AI_MODELS_REL}"
  fi
  if [[ -n "${docker_workspace_root}" ]]; then
    workspace_host_dir="${docker_workspace_root}/system/sensenova-u1"
  elif [[ -n "${NAS_AI_WORKSPACE_ROOT_HOST:-}" ]]; then
    workspace_host_dir="${NAS_AI_WORKSPACE_ROOT_HOST}"
  else
    [[ -n "${host_mount_root}" ]] || sensenova_die "NAS_WEED_MOUNT_HOST is required when NAS_AI_WORKSPACE_ROOT_HOST is absent"
    [[ -n "${NAS_AI_WORKSPACE_REL:-}" ]] || sensenova_die "NAS_AI_WORKSPACE_REL is required when NAS_AI_WORKSPACE_ROOT_HOST is absent"
    workspace_host_dir="${host_mount_root}/${NAS_AI_WORKSPACE_REL}"
  fi
  export SENSENOVA_U1_MODEL_ROOT_HOST="${models_host_dir}/system/sensenova-u1"
  export SENSENOVA_U1_WORKSPACE_HOST="${workspace_host_dir}/gpu"
  export SENSENOVA_U1_SOURCE_HOST="${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source/SenseNova-U1"
  export SENSENOVA_U1_STATE_HOST="${state_root}"
  export SENSENOVA_U1_CONFIG_HOST="${SENSENOVA_U1_STATE_HOST}/config/runtime.json"
  export SENSENOVA_U1_IMAGE="$(sensenova_declared_runtime_image)"
  export SENSENOVA_U1_MODEL_FORMAT="$(sensenova_model_format)"
  export NAS_AI_TORCH_ROCM_IMAGE="${NAS_AI_TORCH_ROCM_IMAGE:-nas-ai-torch-rocm:torch2.9.1-rocm7.2.1-python3.12.13}"
  export SENSENOVA_U1_IMAGE_REGISTRY_PREFIX="${NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-${SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-}}"
  export SENSENOVA_U1_DOCKER_IMAGE_PREFIX="${NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-${SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-}}"
  export SENSENOVA_U1_ALLOW_IMAGE_PULL="${NAS_SENSENOVA_U1_ALLOW_IMAGE_PULL:-${SENSENOVA_U1_ALLOW_IMAGE_PULL:-1}}"
  export SENSENOVA_U1_ALLOW_IMAGE_BUILD="${NAS_SENSENOVA_U1_ALLOW_IMAGE_BUILD:-${SENSENOVA_U1_ALLOW_IMAGE_BUILD:-0}}"
  export SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-}"
  export SENSENOVA_U1_GO_BUILD_IMAGE="${NAS_SENSENOVA_U1_GO_BUILD_IMAGE:-}"
  export SENSENOVA_U1_PIP_INDEX_URL="${NAS_SENSENOVA_U1_PIP_INDEX_URL:-}"
  export SENSENOVA_U1_TORCH_WHEEL_URL="${NAS_SENSENOVA_U1_TORCH_WHEEL_URL:-}"
  export SENSENOVA_U1_TORCHVISION_WHEEL_URL="${NAS_SENSENOVA_U1_TORCHVISION_WHEEL_URL:-}"
  export SENSENOVA_U1_TRITON_WHEEL_URL="${NAS_SENSENOVA_U1_TRITON_WHEEL_URL:-}"
}

sensenova_prepare_compose_env() {
  sensenova_apply_nas_config
  sensenova_apply_source_defaults
  sensenova_resolve_paths
  sensenova_export_compose_env
}

sensenova_try_prepare_compose_env() {
  local config_socket="${NAS_CONFIG_SOCKET:-${NAS_RUN_DIR:-/run/nas}/nas-config.sock}"
  [[ -S "${config_socket}" ]] || return 1
  sensenova_apply_nas_config || return 1
  sensenova_apply_source_defaults || return 1

  local host_mount_root="${NAS_WEED_MOUNT_HOST:-}"
  local models_host_dir="${NAS_AI_MODEL_ROOT_HOST:-${NAS_AI_MODEL_DIR:-}}"
  local docker_workspace_root="${NAS_DOCKER_WORKSPACE_ROOT:-${NAS_STATE_DIR:-/var/lib/nas}/workspaces}"
  local workspace_host_dir="${NAS_AI_WORKSPACE_ROOT_HOST:-}"
  if [[ -z "${models_host_dir}" && ( -z "${host_mount_root}" || -z "${NAS_AI_MODELS_REL:-}" ) ]]; then
    return 1
  fi
  if [[ -z "${docker_workspace_root}" && -z "${workspace_host_dir}" && ( -z "${host_mount_root}" || -z "${NAS_AI_WORKSPACE_REL:-}" ) ]]; then
    return 1
  fi

  sensenova_resolve_paths || return 1
  sensenova_export_compose_env
}

sensenova_export_compose_env() {
  export SENSENOVA_U1_CONFIG_HOST
  export SENSENOVA_U1_MODEL_ROOT_HOST
  export SENSENOVA_U1_WORKSPACE_HOST
  export SENSENOVA_U1_STATE_HOST
  export SENSENOVA_U1_SOURCE_HOST
  export SENSENOVA_U1_IMAGE
  export SENSENOVA_U1_MODEL_FORMAT
  export SENSENOVA_U1_DRI_CARD_GID="${SENSENOVA_U1_DRI_CARD_GID:-44}"
  export SENSENOVA_U1_DRI_RENDER_GID="${SENSENOVA_U1_DRI_RENDER_GID:-992}"
  export NAS_AI_TORCH_ROCM_IMAGE
  export SENSENOVA_U1_DOCKER_IMAGE_PREFIX
  export SENSENOVA_U1_ROCM_RUNTIME_IMAGE
  export SENSENOVA_U1_GO_BUILD_IMAGE
  export SENSENOVA_U1_PIP_INDEX_URL
  export SENSENOVA_U1_TORCH_WHEEL_URL
  export SENSENOVA_U1_TORCHVISION_WHEEL_URL
  export SENSENOVA_U1_TRITON_WHEEL_URL
}

sensenova_export_compose_stop_fallback_env() {
  local fallback_root="/tmp/nas-sensenova-u1-runtime-stop"
  export SENSENOVA_U1_STATE_HOST="${SENSENOVA_U1_STATE_HOST:-${fallback_root}/state}"
  export SENSENOVA_U1_CONFIG_HOST="${SENSENOVA_U1_CONFIG_HOST:-${fallback_root}/config/runtime.json}"
  export SENSENOVA_U1_MODEL_ROOT_HOST="${SENSENOVA_U1_MODEL_ROOT_HOST:-${fallback_root}/models}"
  export SENSENOVA_U1_WORKSPACE_HOST="${SENSENOVA_U1_WORKSPACE_HOST:-${fallback_root}/workspace}"
  export SENSENOVA_U1_SOURCE_HOST="${SENSENOVA_U1_SOURCE_HOST:-${fallback_root}/source}"
  export SENSENOVA_U1_IMAGE="${SENSENOVA_U1_IMAGE:-$(sensenova_declared_runtime_image)}"
  export SENSENOVA_U1_MODEL_FORMAT="${SENSENOVA_U1_MODEL_FORMAT:-2}"
  export NAS_AI_TORCH_ROCM_IMAGE="${NAS_AI_TORCH_ROCM_IMAGE:-nas-ai-torch-rocm:torch2.9.1-rocm7.2.1-python3.12.13}"
  export SENSENOVA_U1_DRI_CARD_GID="${SENSENOVA_U1_DRI_CARD_GID:-44}"
  export SENSENOVA_U1_DRI_RENDER_GID="${SENSENOVA_U1_DRI_RENDER_GID:-992}"
  export SENSENOVA_U1_DOCKER_IMAGE_PREFIX="${SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-}"
  export SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-}"
  export SENSENOVA_U1_GO_BUILD_IMAGE="${SENSENOVA_U1_GO_BUILD_IMAGE:-}"
  export SENSENOVA_U1_PIP_INDEX_URL="${SENSENOVA_U1_PIP_INDEX_URL:-}"
  export SENSENOVA_U1_TORCH_WHEEL_URL="${SENSENOVA_U1_TORCH_WHEEL_URL:-}"
  export SENSENOVA_U1_TORCHVISION_WHEEL_URL="${SENSENOVA_U1_TORCHVISION_WHEEL_URL:-}"
  export SENSENOVA_U1_TRITON_WHEEL_URL="${SENSENOVA_U1_TRITON_WHEEL_URL:-}"
}

sensenova_wait_runtime_health_contract() {
  local socket_path="${1:-/run/nas/sensenova-u1/runtime.sock}"
  local timeout_seconds="${2:-120}"
  python3 - "${socket_path}" "${timeout_seconds}" <<'PY'
import http.client
import json
import socket
import sys
import time

socket_path = sys.argv[1]
deadline = time.time() + int(sys.argv[2])
required_fields = ("runtimeStatus", "capabilityStatus", "reasonCode")


class UnixHTTPConnection(http.client.HTTPConnection):
    def connect(self):
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(3)
        sock.connect(socket_path)
        self.sock = sock


last_error = ""
while time.time() < deadline:
    try:
        conn = UnixHTTPConnection("unix", timeout=3)
        conn.request("GET", "/health")
        response = conn.getresponse()
        body = response.read()
        if response.status == 200:
            payload = json.loads(body.decode("utf-8"))
            if all(isinstance(payload.get(field), int) for field in required_fields):
                raise SystemExit(0)
            last_error = "health response does not expose capability contract"
        else:
            last_error = f"health status={response.status}"
    except Exception as exc:
        last_error = str(exc)
    time.sleep(2)

print(f"[sensenova-u1][error] runtime health contract check failed: {last_error}", file=sys.stderr)
raise SystemExit(1)
PY
}

sensenova_detect_dri_gid() {
  local var_name="$1"
  local node_glob="$2"
  local fallback_gid="$3"
  local current_value="${!var_name:-}"
  if [[ -n "${current_value}" && "${current_value}" =~ ^[0-9]+$ ]]; then
    export "${var_name}=${current_value}"
    return 0
  fi
  local node detected_gid
  node="$(find /dev/dri -maxdepth 1 -type c -name "${node_glob}" 2>/dev/null | sort | head -n 1 || true)"
  if [[ -n "${node}" ]]; then
    detected_gid="$(stat -c '%g' "${node}" 2>/dev/null || true)"
    if [[ "${detected_gid}" =~ ^[0-9]+$ ]]; then
      export "${var_name}=${detected_gid}"
      return 0
    fi
  fi
  export "${var_name}=${fallback_gid}"
}

sensenova_write_runtime_config() {
  mkdir -p "$(dirname "${SENSENOVA_U1_CONFIG_HOST}")" \
    "${SENSENOVA_U1_STATE_HOST}/tasks" \
    "${SENSENOVA_U1_STATE_HOST}/logs" \
    "${SENSENOVA_U1_WORKSPACE_HOST}/outputs"
  python3 - "${SENSENOVA_U1_CONFIG_HOST}" <<'PY'
import json
import os
import sys

path = sys.argv[1]
model_format = int(os.environ.get("SENSENOVA_U1_MODEL_FORMAT", "2"))
device_policy = int(os.environ.get("NAS_SENSENOVA_U1_DEVICE_POLICY", "1"))
data = {
    "service_name": "sensenova-u1-runtime",
    "socket_path": "/run/nas/sensenova-u1/runtime.sock",
    "registry_socket_path": os.environ.get("NAS_SERVICE_REGISTRY_SOCKET", "/run/nas/service-registry.sock"),
    "workspace_root": "/workspace",
    "model_root": "/models/sensenova-u1",
    "state_db_path": "/state/tasks/tasks.sqlite",
    "log_dir": "/state/logs",
    "output_dir": "/workspace/outputs",
    "python_bin": "/usr/local/bin/sensenova-python",
    "sensenova_home": "/runtime/SenseNova-U1",
    "t2i_script": "/runtime/SenseNova-U1/examples/t2i/inference.py",
    "editing_script": "/runtime/SenseNova-U1/examples/editing/inference.py",
    "vqa_script": "/runtime/SenseNova-U1/examples/vqa/inference.py",
    "model_format": model_format,
    "base_model_path": "/models/sensenova-u1/base",
    "gguf_path": "/models/sensenova-u1/gguf/SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf",
    "runtime_source_path": "/runtime/SenseNova-U1",
    "default_width": 2048,
    "default_height": 2048,
    "default_steps": 8,
    "default_seed": 42,
    "default_timeout_sec": 0,
    "device": os.environ.get("NAS_SENSENOVA_U1_DEVICE", "cuda"),
    "dtype": os.environ.get("NAS_SENSENOVA_U1_DTYPE", "bfloat16"),
    "attn_backend": os.environ.get("NAS_SENSENOVA_U1_ATTN_BACKEND", "sdpa"),
    "vram_mode": os.environ.get("NAS_SENSENOVA_U1_VRAM_MODE", "balanced"),
    "device_policy": device_policy,
    "gpu_device": os.environ.get("NAS_SENSENOVA_U1_GPU_DEVICE", "cuda"),
    "gpu_dtype": os.environ.get("NAS_SENSENOVA_U1_GPU_DTYPE", "bfloat16"),
}
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
}

sensenova_write_model_status() {
  local status="$1"
  local reason="$2"
  mkdir -p "${SENSENOVA_U1_STATE_HOST}"
  python3 - "${SENSENOVA_U1_STATE_HOST}/model-status.json" "${status}" "${reason}" <<'PY'
import json
import sys
from datetime import datetime, timezone

path, status, reason = sys.argv[1], int(sys.argv[2]), sys.argv[3]
payload = {
    "component_id": "ai.sensenova-u1",
    "status": status,
    "reason": reason,
    "updated_at": datetime.now(timezone.utc).isoformat(),
}
with open(path, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
}

sensenova_enqueue_download() {
  local role="$1"
  local source_url="$2"
  local dest_path="$3"
  local sha256="$4"
  local request_path="${5:-}"
  [[ -n "${source_url}" ]] || return 1
  [[ -n "${NAS_DOWNLOAD_MANAGER_URL:-}" ]] || return 1
  python3 - "${NAS_DOWNLOAD_MANAGER_URL}" "${NAS_DOWNLOAD_MANAGER_TOKEN:-}" "${role}" "${source_url}" "${dest_path}" "${sha256}" "${request_path}" <<'PY'
import json
import os
import sys
import urllib.request

base, token, role, source_url, dest_path, sha256, request_path = sys.argv[1:8]
payload = {
    "kind": "model",
    "scope": "system",
    "source_url": source_url,
    "dest_path": dest_path,
    "sha256": sha256,
    "expected_bytes": 0,
    "metadata": {"component_id": "ai.sensenova-u1", "role": int(role)},
}
if request_path and os.path.exists(request_path):
    try:
        with open(request_path, "r", encoding="utf-8") as f:
            request_payload = json.load(f)
        for item in request_payload.get("items", []):
            if int(item.get("role", 0)) == int(role):
                allow_patterns = item.get("allow_patterns")
                if isinstance(allow_patterns, list) and allow_patterns:
                    payload["allow_patterns"] = [str(v) for v in allow_patterns if str(v)]
                    payload["metadata"]["allow_patterns"] = payload["allow_patterns"]
    except Exception as exc:
        print("[sensenova-u1][warn] failed to read download request metadata: %s" % exc, file=sys.stderr)
body = json.dumps(payload).encode("utf-8")
req = urllib.request.Request(base.rstrip("/") + "/v1/downloads/enqueue", data=body, method="POST")
req.add_header("Content-Type", "application/json")
if token:
    req.add_header("Authorization", "Bearer " + token)
with urllib.request.urlopen(req, timeout=8) as resp:
    raw = resp.read().decode("utf-8")
    print(raw)
    if request_path and os.path.exists(request_path):
        try:
            response_payload = json.loads(raw or "{}")
            job_id = str(response_payload.get("job_id") or "").strip()
            if job_id:
                with open(request_path, "r", encoding="utf-8") as f:
                    request_payload = json.load(f)
                for item in request_payload.get("items", []):
                    if int(item.get("role", 0)) == int(role):
                        item["job_id"] = job_id
                        item["download_status"] = 1
                with open(request_path, "w", encoding="utf-8") as f:
                    json.dump(request_payload, f, ensure_ascii=False, indent=2)
                    f.write("\n")
        except Exception as exc:
            print("[sensenova-u1][warn] failed to persist download job id: %s" % exc, file=sys.stderr)
PY
}

sensenova_enqueue_request_downloads() {
  local request_path="$1"
  [[ -f "${request_path}" ]] || return 0
  while IFS=$'\t' read -r role source_url dest_path sha256; do
    [[ -n "${role}" ]] || continue
    sensenova_enqueue_download "${role}" "${source_url}" "${dest_path}" "${sha256}" "${request_path}" || true
  done < <(python3 - "${request_path}" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as handle:
    payload = json.load(handle)
for item in payload.get("items", []):
    if item.get("ready"):
        continue
    source_url = str(item.get("source_url") or "").strip()
    if not source_url:
        continue
    role = int(item.get("role") or 0)
    dest_path = str(item.get("dest_path") or "").strip()
    sha256 = str(item.get("sha256") or "").strip()
    if role and dest_path:
        print(f"{role}\t{source_url}\t{dest_path}\t{sha256}")
PY
)
}

sensenova_model_assets_ready() {
  local source="${SENSENOVA_U1_SOURCE_HOST}"
  local gguf="${SENSENOVA_U1_MODEL_ROOT_HOST}/gguf/SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf"
  [[ -d "${source}" ]] || return 1
  [[ -s "${gguf}" ]] || return 1
  sensenova_base_assets_ready || return 1
}

sensenova_base_assets_ready() {
  local base="${SENSENOVA_U1_MODEL_ROOT_HOST}/base"
  local required=(
    "config.json"
    "tokenizer_config.json"
    "special_tokens_map.json"
    "added_tokens.json"
    "chat_template.jinja"
    "merges.txt"
    "vocab.json"
    "model.safetensors.index.json"
  )
  local file
  [[ -d "${base}" ]] || return 1
  for file in "${required[@]}"; do
    [[ -s "${base}/${file}" ]] || return 1
  done
}

sensenova_unpack_downloaded_archives() {
  if [[ ! -d "${SENSENOVA_U1_SOURCE_HOST}" ]]; then
    local runtime_archive=""
    if [[ -s "${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source.tar.gz" ]]; then
      runtime_archive="${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source.tar.gz"
    elif [[ -s "${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source.tar.zst" ]]; then
      runtime_archive="${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source.tar.zst"
    fi
    if [[ -n "${runtime_archive}" ]]; then
      mkdir -p "${SENSENOVA_U1_SOURCE_HOST}"
      tar -xf "${runtime_archive}" -C "${SENSENOVA_U1_SOURCE_HOST}" --strip-components=1
    fi
  fi
  if [[ ! -d "${SENSENOVA_U1_MODEL_ROOT_HOST}/base" && -s "${SENSENOVA_U1_MODEL_ROOT_HOST}/base.tar.zst" ]]; then
    mkdir -p "${SENSENOVA_U1_MODEL_ROOT_HOST}/base"
    tar -xf "${SENSENOVA_U1_MODEL_ROOT_HOST}/base.tar.zst" -C "${SENSENOVA_U1_MODEL_ROOT_HOST}/base" --strip-components=1
  fi
}

sensenova_prepare_missing_assets() {
  local request_path="${SENSENOVA_U1_STATE_HOST}/model-download-request.json"
  local manifest_path="${SENSENOVA_U1_APP_ROOT}/manifests/model-requirements.json"
  mkdir -p "${SENSENOVA_U1_MODEL_ROOT_HOST}/gguf" \
    "${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source" \
    "${SENSENOVA_U1_STATE_HOST}"
  python3 - "${request_path}" "${manifest_path}" "${SENSENOVA_U1_MODEL_ROOT_HOST}" "${SENSENOVA_U1_SOURCE_HOST}" "${NAS_SOURCE_PROFILE:-cn}" <<'PY'
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote, urlencode

request_path, manifest_path, model_root, source_host, source_profile = sys.argv[1:6]
source_profile = "global" if source_profile in ("global", "overseas", "official") else "cn"

with open(manifest_path, "r", encoding="utf-8") as handle:
    manifest = json.load(handle)

def config_value(key):
    if not key:
        return ""
    return str(os.environ.get(key, "")).strip()

def is_floating_revision(value):
    return value in ("", "main", "master", "latest", "HEAD") or value.startswith("refs/heads/")

def require_pinned_revision(key, value):
    if is_floating_revision(value):
        raise SystemExit(f"{key} must be a pinned immutable revision, got: {value or '<empty>'}")

def hf_endpoint(file_def):
    endpoint = config_value(file_def.get("endpoint_key"))
    if endpoint:
        return endpoint.rstrip("/")
    if source_profile == "cn":
        return "https://hf-mirror.com"
    return "https://huggingface.co"

def hf_file_url(file_def, revision):
    endpoint = hf_endpoint(file_def)
    repo = str(file_def.get("default_repo") or "").strip()
    filename = config_value("NAS_SENSENOVA_U1_GGUF_FILENAME") or str(file_def.get("default_filename") or "").strip()
    return f"{endpoint}/{repo}/resolve/{quote(revision, safe='')}/{quote(filename, safe='/')}"

def hf_snapshot_url(file_def, revision):
    endpoint = hf_endpoint(file_def)
    repo = str(file_def.get("default_repo") or "").strip()
    allow_patterns = [str(item) for item in file_def.get("allow_patterns") or [] if str(item)]
    query = {"endpoint": endpoint, "revision": revision}
    if allow_patterns:
        query["allow_patterns"] = ",".join(allow_patterns)
    return f"hf://{repo}?{urlencode(query)}"

def manifest_dest_path(file_path, target_root):
    text = str(file_path or "").strip().lstrip("/")
    root = str(target_root or "").strip().strip("/")
    if root and text == root:
        rel = ""
    elif root and text.startswith(root + "/"):
        rel = text[len(root) + 1:]
    else:
        rel = text
    return str(Path(model_root, rel))

def file_ready(path):
    return os.path.exists(path) and os.path.getsize(path) > 0

def files_ready(root, files):
    for item in files:
        path = os.path.join(root, str(item))
        if not file_ready(path):
            return False
    return True

def resolve_source_url(file_def, missing_config_keys):
    source_url_key = file_def.get("source_url_key")
    source_url = config_value(source_url_key)
    if source_url:
        return source_url

    if source_profile == "cn":
        profile_key = file_def.get("cn_source_url_key")
    else:
        profile_key = file_def.get("global_source_url_key")
    profile_url = config_value(profile_key)
    if profile_url:
        return profile_url

    revision_key = file_def.get("revision_key")
    revision = config_value(revision_key)
    default_repo = str(file_def.get("default_repo") or "").strip()
    if default_repo and revision:
        require_pinned_revision(revision_key, revision)
        if int(file_def.get("download_type") or 0) == 2:
            return hf_snapshot_url(file_def, revision)
        return hf_file_url(file_def, revision)

    if default_repo and revision_key:
        missing_config_keys.add(str(revision_key))
    elif profile_key:
        missing_config_keys.add(str(profile_key))
    elif source_url_key:
        missing_config_keys.add(str(source_url_key))
    return ""

def resolve_sha256(file_def, missing_config_keys):
    key = file_def.get("sha256_key")
    value = config_value(key)
    if not value and file_def.get("require_sha256") and key:
        missing_config_keys.add(str(key))
    return value

models = manifest.get("models") or []
if not models:
    raise SystemExit("model requirements manifest has no models")
model = models[0]
target_root = model.get("target_root") or "system/sensenova-u1"
missing_config_keys = set()
items = []
for file_def in model.get("files") or []:
    role = int(file_def.get("role") or 0)
    download_type = int(file_def.get("download_type") or 0)
    source_url = resolve_source_url(file_def, missing_config_keys)
    sha256 = resolve_sha256(file_def, missing_config_keys)
    allow_patterns = [str(item) for item in file_def.get("allow_patterns") or [] if str(item)]
    if download_type == 3:
        dest_path = os.path.join(model_root, "runtime-source.tar.gz")
        ready = os.path.isdir(source_host)
    else:
        dest_path = manifest_dest_path(file_def.get("path"), target_root)
        if download_type == 2:
            ready = files_ready(dest_path, allow_patterns)
        else:
            ready = file_ready(dest_path)
    item = {
        "role": role,
        "download_type": download_type,
        "source_url": source_url,
        "sha256": sha256,
        "dest_path": dest_path,
        "ready": ready,
    }
    if allow_patterns:
        item["allow_patterns"] = allow_patterns
    if download_type == 3:
        item["extract_to"] = source_host
    items.append(item)

payload = {
    "component_id": "ai.sensenova-u1",
    "status": 0,
    "config_status": 1 if not missing_config_keys else 2,
    "missing_config_keys": sorted(missing_config_keys),
    "created_at": datetime.now(timezone.utc).isoformat(),
    "items": items,
}
with open(request_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
  sensenova_enqueue_request_downloads "${request_path}"
}
