#!/usr/bin/env bash
# shellcheck shell=bash

sensenova_log() { echo "[sensenova-u1] $*"; }
sensenova_warn() { echo "[sensenova-u1][warn] $*" >&2; }
sensenova_die() { echo "[sensenova-u1][error] $*" >&2; exit 1; }

sensenova_docker_login_registry() {
  local registry="${NAS_SENSENOVA_U1_REGISTRY_HOST:-docker.nexusgen.one}"
  source "${ROOT}/scripts/nas-docker-registry-auth.sh"
  nas_docker_registry_login \
    "${registry}" \
    "${registry}/sensenova/nas-ai-rocm-base:rocm-6.3" \
    "NAS_SENSENOVA_U1"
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
    "NAS_SENSENOVA_U1_IMAGE",
    "NAS_SENSENOVA_U1_REGISTRY_HOST",
    "NAS_SENSENOVA_U1_REGISTRY_USERNAME",
    "NAS_SENSENOVA_U1_REGISTRY_PASSWORD",
    "NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX",
    "NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX",
    "NAS_SENSENOVA_U1_ALLOW_IMAGE_PULL",
    "NAS_SENSENOVA_U1_ALLOW_IMAGE_BUILD",
    "NAS_SENSENOVA_U1_HF_ENDPOINT",
    "NAS_SENSENOVA_U1_GGUF_REPO",
    "NAS_SENSENOVA_U1_GGUF_FILENAME",
    "NAS_SENSENOVA_U1_BASE_REPO",
    "NAS_SENSENOVA_U1_BASE_REVISION",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_CN_URL",
    "NAS_SENSENOVA_U1_RUNTIME_SOURCE_GLOBAL_URL",
    "NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE",
    "NAS_SENSENOVA_U1_GO_BUILD_IMAGE",
    "NAS_SENSENOVA_U1_PIP_INDEX_URL",
    "NAS_SENSENOVA_U1_TORCH_ROCM_INDEX_URL",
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

sensenova_hf_url() {
  local repo="$1"
  local revision="$2"
  local file="$3"
  local endpoint="${NAS_SENSENOVA_U1_HF_ENDPOINT:-}"
  if [[ -z "${endpoint}" ]]; then
    if [[ "$(sensenova_normalize_source_profile)" == "cn" ]]; then
      endpoint="https://hf-mirror.com"
    else
      endpoint="https://huggingface.co"
    fi
  fi
  python3 - "${endpoint}" "${repo}" "${revision}" "${file}" <<'PY'
import sys
from urllib.parse import quote
endpoint, repo, revision, filename = sys.argv[1:5]
endpoint = endpoint.rstrip("/")
print(f"{endpoint}/{repo}/resolve/{quote(revision, safe='')}/{quote(filename, safe='/')}")
PY
}

sensenova_hf_snapshot_url() {
  local repo="$1"
  local revision="$2"
  shift 2
  local endpoint="${NAS_SENSENOVA_U1_HF_ENDPOINT:-}"
  if [[ -z "${endpoint}" ]]; then
    if [[ "$(sensenova_normalize_source_profile)" == "cn" ]]; then
      endpoint="https://hf-mirror.com"
    else
      endpoint="https://huggingface.co"
    fi
  fi
  python3 - "${endpoint}" "${repo}" "${revision}" "$@" <<'PY'
import sys
from urllib.parse import urlencode
endpoint, repo, revision = sys.argv[1:4]
allow_patterns = [item for item in sys.argv[4:] if item]
query_values = {"endpoint": endpoint.rstrip("/"), "revision": revision}
if allow_patterns:
    query_values["allow_patterns"] = ",".join(allow_patterns)
query = urlencode(query_values)
print(f"hf://{repo}?{query}")
PY
}

sensenova_apply_source_defaults() {
  local profile
  profile="$(sensenova_normalize_source_profile)"
  export NAS_SOURCE_PROFILE="${profile}"

  local gguf_repo="${NAS_SENSENOVA_U1_GGUF_REPO:-smthem/SenseNova-U1-8B-MoT-Merger-gguf}"
  local gguf_file="${NAS_SENSENOVA_U1_GGUF_FILENAME:-SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf}"
  local base_repo="${NAS_SENSENOVA_U1_BASE_REPO:-sensenova/SenseNova-U1-8B-MoT}"
  local base_revision="${NAS_SENSENOVA_U1_BASE_REVISION:-main}"
  local base_allow_patterns=(
    "config.json"
    "tokenizer_config.json"
    "special_tokens_map.json"
    "added_tokens.json"
    "chat_template.jinja"
    "merges.txt"
    "vocab.json"
    "model.safetensors.index.json"
  )

  if [[ -z "${NAS_SENSENOVA_U1_HF_ENDPOINT:-}" ]]; then
    if [[ "${profile}" == "cn" ]]; then
      export NAS_SENSENOVA_U1_HF_ENDPOINT="https://hf-mirror.com"
    else
      export NAS_SENSENOVA_U1_HF_ENDPOINT="https://huggingface.co"
    fi
  fi
  export NAS_SENSENOVA_U1_GGUF_SOURCE_URL="${NAS_SENSENOVA_U1_GGUF_SOURCE_URL:-$(sensenova_hf_url "${gguf_repo}" main "${gguf_file}")}"
  export NAS_SENSENOVA_U1_BASE_SOURCE_URL="${NAS_SENSENOVA_U1_BASE_SOURCE_URL:-$(sensenova_hf_snapshot_url "${base_repo}" "${base_revision}" "${base_allow_patterns[@]}")}"

  if [[ -z "${NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL:-}" ]]; then
    if [[ "${profile}" == "cn" ]]; then
      export NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL="${NAS_SENSENOVA_U1_RUNTIME_SOURCE_CN_URL:-https://ghfast.top/https://github.com/OpenSenseNova/SenseNova-U1/archive/refs/heads/main.tar.gz}"
    else
      export NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL="${NAS_SENSENOVA_U1_RUNTIME_SOURCE_GLOBAL_URL:-https://github.com/OpenSenseNova/SenseNova-U1/archive/refs/heads/main.tar.gz}"
    fi
  fi

  if [[ "${profile}" == "cn" ]]; then
    export NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX="${NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-docker.nexusgen.one/sensenova}"
    export NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX="${NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-docker.nexusgen.one/dockerhub}"
    export NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-docker.nexusgen.one/dockerhub/rocm/dev-ubuntu-22.04:6.3}"
    export NAS_SENSENOVA_U1_GO_BUILD_IMAGE="${NAS_SENSENOVA_U1_GO_BUILD_IMAGE:-docker.nexusgen.one/dockerhub/library/golang:1.24-bookworm}"
    export NAS_SENSENOVA_U1_PIP_INDEX_URL="${NAS_SENSENOVA_U1_PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"
    export NAS_SENSENOVA_U1_TORCH_ROCM_INDEX_URL="${NAS_SENSENOVA_U1_TORCH_ROCM_INDEX_URL:-https://mirrors.aliyun.com/pytorch-wheels/rocm6.3}"
  else
    export NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-rocm/dev-ubuntu-22.04:6.3}"
    export NAS_SENSENOVA_U1_GO_BUILD_IMAGE="${NAS_SENSENOVA_U1_GO_BUILD_IMAGE:-golang:1.24-bookworm}"
    export NAS_SENSENOVA_U1_PIP_INDEX_URL="${NAS_SENSENOVA_U1_PIP_INDEX_URL:-https://pypi.org/simple}"
    export NAS_SENSENOVA_U1_TORCH_ROCM_INDEX_URL="${NAS_SENSENOVA_U1_TORCH_ROCM_INDEX_URL:-https://download.pytorch.org/whl/rocm6.3}"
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
  export SENSENOVA_U1_IMAGE="${NAS_SENSENOVA_U1_IMAGE:-nas-ai-sensenova-u1-runtime:202606.16}"
  export NAS_AI_TORCH_ROCM_IMAGE="${NAS_AI_TORCH_ROCM_IMAGE:-nas-ai-torch-rocm:torch-rocm6.3}"
  export SENSENOVA_U1_IMAGE_REGISTRY_PREFIX="${NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-${SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-}}"
  export SENSENOVA_U1_DOCKER_IMAGE_PREFIX="${NAS_SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-${SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-}}"
  export SENSENOVA_U1_ALLOW_IMAGE_PULL="${NAS_SENSENOVA_U1_ALLOW_IMAGE_PULL:-${SENSENOVA_U1_ALLOW_IMAGE_PULL:-1}}"
  export SENSENOVA_U1_ALLOW_IMAGE_BUILD="${NAS_SENSENOVA_U1_ALLOW_IMAGE_BUILD:-${SENSENOVA_U1_ALLOW_IMAGE_BUILD:-0}}"
  export SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${NAS_SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-}"
  export SENSENOVA_U1_GO_BUILD_IMAGE="${NAS_SENSENOVA_U1_GO_BUILD_IMAGE:-}"
  export SENSENOVA_U1_PIP_INDEX_URL="${NAS_SENSENOVA_U1_PIP_INDEX_URL:-}"
  export SENSENOVA_U1_TORCH_ROCM_INDEX_URL="${NAS_SENSENOVA_U1_TORCH_ROCM_INDEX_URL:-}"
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
  export SENSENOVA_U1_DRI_CARD_GID="${SENSENOVA_U1_DRI_CARD_GID:-44}"
  export SENSENOVA_U1_DRI_RENDER_GID="${SENSENOVA_U1_DRI_RENDER_GID:-992}"
  export NAS_AI_TORCH_ROCM_IMAGE
  export SENSENOVA_U1_DOCKER_IMAGE_PREFIX
  export SENSENOVA_U1_ROCM_RUNTIME_IMAGE
  export SENSENOVA_U1_GO_BUILD_IMAGE
  export SENSENOVA_U1_PIP_INDEX_URL
  export SENSENOVA_U1_TORCH_ROCM_INDEX_URL
}

sensenova_export_compose_stop_fallback_env() {
  local fallback_root="/tmp/nas-sensenova-u1-runtime-stop"
  export SENSENOVA_U1_STATE_HOST="${SENSENOVA_U1_STATE_HOST:-${fallback_root}/state}"
  export SENSENOVA_U1_CONFIG_HOST="${SENSENOVA_U1_CONFIG_HOST:-${fallback_root}/config/runtime.json}"
  export SENSENOVA_U1_MODEL_ROOT_HOST="${SENSENOVA_U1_MODEL_ROOT_HOST:-${fallback_root}/models}"
  export SENSENOVA_U1_WORKSPACE_HOST="${SENSENOVA_U1_WORKSPACE_HOST:-${fallback_root}/workspace}"
  export SENSENOVA_U1_SOURCE_HOST="${SENSENOVA_U1_SOURCE_HOST:-${fallback_root}/source}"
  export SENSENOVA_U1_IMAGE="${SENSENOVA_U1_IMAGE:-${NAS_SENSENOVA_U1_IMAGE:-nas-ai-sensenova-u1-runtime:202606.16}}"
  export NAS_AI_TORCH_ROCM_IMAGE="${NAS_AI_TORCH_ROCM_IMAGE:-nas-ai-torch-rocm:torch-rocm6.3}"
  export SENSENOVA_U1_DRI_CARD_GID="${SENSENOVA_U1_DRI_CARD_GID:-44}"
  export SENSENOVA_U1_DRI_RENDER_GID="${SENSENOVA_U1_DRI_RENDER_GID:-992}"
  export SENSENOVA_U1_DOCKER_IMAGE_PREFIX="${SENSENOVA_U1_DOCKER_IMAGE_PREFIX:-}"
  export SENSENOVA_U1_ROCM_RUNTIME_IMAGE="${SENSENOVA_U1_ROCM_RUNTIME_IMAGE:-}"
  export SENSENOVA_U1_GO_BUILD_IMAGE="${SENSENOVA_U1_GO_BUILD_IMAGE:-}"
  export SENSENOVA_U1_PIP_INDEX_URL="${SENSENOVA_U1_PIP_INDEX_URL:-}"
  export SENSENOVA_U1_TORCH_ROCM_INDEX_URL="${SENSENOVA_U1_TORCH_ROCM_INDEX_URL:-}"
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
data = {
    "service_name": "sensenova-u1-runtime",
    "socket_path": "/run/nas/sensenova-u1/runtime.sock",
    "registry_socket_path": os.environ.get("NAS_SERVICE_REGISTRY_SOCKET", "/run/nas/service-registry.sock"),
    "workspace_root": "/workspace",
    "model_root": "/models/sensenova-u1",
    "state_db_path": "/state/tasks/tasks.sqlite",
    "log_dir": "/state/logs",
    "output_dir": "/workspace/outputs",
    "python_bin": "/opt/venv/bin/python",
    "sensenova_home": "/runtime/SenseNova-U1",
    "t2i_script": "/runtime/SenseNova-U1/examples/t2i/inference.py",
    "editing_script": "/runtime/SenseNova-U1/examples/editing/inference.py",
    "vqa_script": "/runtime/SenseNova-U1/examples/vqa/inference.py",
    "base_model_path": "/models/sensenova-u1/base",
    "gguf_path": "/models/sensenova-u1/gguf/SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf",
    "runtime_source_path": "/runtime/SenseNova-U1",
    "default_width": 2048,
    "default_height": 2048,
    "default_steps": 8,
    "default_seed": 42,
    "default_timeout_sec": 0,
    "device": "cuda",
    "dtype": "bfloat16",
    "attn_backend": "sdpa",
    "vram_mode": "balanced",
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

sensenova_model_assets_ready() {
  local gguf="${SENSENOVA_U1_MODEL_ROOT_HOST}/gguf/SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf"
  local source="${SENSENOVA_U1_SOURCE_HOST}"
  [[ -s "${gguf}" && -d "${source}" ]] && sensenova_base_assets_ready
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
  mkdir -p "${SENSENOVA_U1_MODEL_ROOT_HOST}/gguf" \
    "${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source" \
    "${SENSENOVA_U1_STATE_HOST}"
  python3 - "${request_path}" "${SENSENOVA_U1_MODEL_ROOT_HOST}" "${SENSENOVA_U1_SOURCE_HOST}" <<'PY'
import json
import os
import sys
from datetime import datetime, timezone

request_path, model_root, source_host = sys.argv[1:4]
base_allow_patterns = [
    "config.json",
    "tokenizer_config.json",
    "special_tokens_map.json",
    "added_tokens.json",
    "chat_template.jinja",
    "merges.txt",
    "vocab.json",
    "model.safetensors.index.json",
]
base_root = os.path.join(model_root, "base")
def files_ready(root, files):
    for item in files:
        path = os.path.join(root, item)
        if not os.path.exists(path) or os.path.getsize(path) <= 0:
            return False
    return True

base_ready = files_ready(base_root, base_allow_patterns)
items = [
    {
        "role": 1,
        "source_url": os.environ.get("NAS_SENSENOVA_U1_GGUF_SOURCE_URL", ""),
        "sha256": os.environ.get("NAS_SENSENOVA_U1_GGUF_SHA256", ""),
        "dest_path": os.path.join(model_root, "gguf", "SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf"),
        "ready": os.path.getsize(os.path.join(model_root, "gguf", "SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf")) > 0 if os.path.exists(os.path.join(model_root, "gguf", "SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf")) else False,
    },
    {
        "role": 2,
        "download_type": 2,
        "source_url": os.environ.get("NAS_SENSENOVA_U1_BASE_SOURCE_URL", ""),
        "sha256": os.environ.get("NAS_SENSENOVA_U1_BASE_SHA256", ""),
        "dest_path": base_root,
        "allow_patterns": base_allow_patterns,
        "ready": base_ready,
    },
    {
        "role": 3,
        "download_type": 3,
        "source_url": os.environ.get("NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL", ""),
        "sha256": os.environ.get("NAS_SENSENOVA_U1_RUNTIME_SOURCE_SHA256", ""),
        "dest_path": os.path.join(model_root, "runtime-source.tar.gz"),
        "extract_to": source_host,
        "ready": os.path.isdir(source_host),
    },
]
payload = {
    "component_id": "ai.sensenova-u1",
    "status": 0,
    "created_at": datetime.now(timezone.utc).isoformat(),
    "items": items,
}
with open(request_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
  local gguf="${SENSENOVA_U1_MODEL_ROOT_HOST}/gguf/SenseNova-U1-8B-MoT-8step-Q4_K_S.gguf"
  if [[ ! -s "${gguf}" ]]; then
    sensenova_enqueue_download 1 "${NAS_SENSENOVA_U1_GGUF_SOURCE_URL:-}" "${gguf}" "${NAS_SENSENOVA_U1_GGUF_SHA256:-}" "${request_path}" || true
  fi
  if ! sensenova_base_assets_ready; then
    sensenova_enqueue_download 2 "${NAS_SENSENOVA_U1_BASE_SOURCE_URL:-}" "${SENSENOVA_U1_MODEL_ROOT_HOST}/base" "${NAS_SENSENOVA_U1_BASE_SHA256:-}" "${request_path}" || true
  fi
  if [[ ! -d "${SENSENOVA_U1_SOURCE_HOST}" ]]; then
    sensenova_enqueue_download 3 "${NAS_SENSENOVA_U1_RUNTIME_SOURCE_URL:-}" "${SENSENOVA_U1_MODEL_ROOT_HOST}/runtime-source.tar.gz" "${NAS_SENSENOVA_U1_RUNTIME_SOURCE_SHA256:-}" "${request_path}" || true
  fi
}
