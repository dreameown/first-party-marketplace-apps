#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE_TAR_DIR="${SENSENOVA_U1_IMAGE_TAR_DIR:-${ROOT}/images}"
REGISTRY_PREFIX="${SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-${NAS_SENSENOVA_U1_IMAGE_REGISTRY_PREFIX:-}}"
ALLOW_PULL="${SENSENOVA_U1_ALLOW_IMAGE_PULL:-${NAS_SENSENOVA_U1_ALLOW_IMAGE_PULL:-1}}"
ALLOW_BUILD="${SENSENOVA_U1_ALLOW_IMAGE_BUILD:-${NAS_SENSENOVA_U1_ALLOW_IMAGE_BUILD:-0}}"

log() { echo "[sensenova-u1-images] $*"; }
die() { echo "[sensenova-u1-images][error] $*" >&2; exit 1; }

image_ref() {
  local image="$1"
  if [[ -n "${REGISTRY_PREFIX}" ]]; then
    printf '%s/%s\n' "${REGISTRY_PREFIX%/}" "${image}"
  else
    printf '%s\n' "${image}"
  fi
}

profile_build_args() {
  local image="$1"
  local build_args_json="$2"
  python3 - "${image}" "${build_args_json}" <<'PY'
import json
import os
import sys

image = sys.argv[1]
data = json.loads(sys.argv[2] or "{}")

def put_if(name, value):
    if value:
        data[name] = value

if image.startswith("nas-ai-rocm-base:"):
    put_if("ROCM_RUNTIME_IMAGE", os.environ.get("SENSENOVA_U1_ROCM_RUNTIME_IMAGE", ""))
elif image.startswith("nas-ai-torch-rocm:"):
    put_if("TORCH_ROCM_INDEX_URL", os.environ.get("SENSENOVA_U1_TORCH_ROCM_INDEX_URL", ""))
elif image.startswith("nas-ai-sensenova-u1-runtime:"):
    put_if("GO_BUILD_IMAGE", os.environ.get("SENSENOVA_U1_GO_BUILD_IMAGE", ""))
    put_if("PIP_INDEX_URL", os.environ.get("SENSENOVA_U1_PIP_INDEX_URL", ""))
    put_if("NAS_AI_TORCH_ROCM_IMAGE", os.environ.get("NAS_AI_TORCH_ROCM_IMAGE", ""))

print(json.dumps(data, separators=(",", ":")))
PY
}

ensure_image() {
  local image="$1"
  local tar_name="$2"
  local dockerfile="$3"
  local build_args_json="$4"
  local local_ref remote_ref tar_path
  local_ref="${image}"
  remote_ref="$(image_ref "${image}")"
  tar_path="${IMAGE_TAR_DIR}/${tar_name}"

  if docker image inspect "${local_ref}" >/dev/null 2>&1; then
    log "image already present: ${local_ref}"
    return 0
  fi

  if [[ -f "${tar_path}" ]]; then
    log "docker load ${tar_path}"
    docker load -i "${tar_path}"
    if docker image inspect "${local_ref}" >/dev/null 2>&1; then
      return 0
    fi
    if [[ "${remote_ref}" != "${local_ref}" ]] && docker image inspect "${remote_ref}" >/dev/null 2>&1; then
      docker tag "${remote_ref}" "${local_ref}"
      return 0
    fi
    die "image tar loaded but did not provide ${local_ref}: ${tar_path}"
  fi

  if [[ "${ALLOW_PULL}" == "1" ]]; then
    log "docker pull ${remote_ref}"
    if docker pull "${remote_ref}"; then
      if [[ "${remote_ref}" != "${local_ref}" ]]; then
        docker tag "${remote_ref}" "${local_ref}"
      fi
      return 0
    fi
  fi

  if [[ "${ALLOW_BUILD}" == "1" ]]; then
    local dockerfile_path="${ROOT}/${dockerfile}"
    if [[ ! -f "${dockerfile_path}" ]]; then
      dockerfile_path="${ROOT}/../${dockerfile}"
    fi
    [[ -f "${dockerfile_path}" ]] || die "Dockerfile missing for ${local_ref}: ${dockerfile}"
    log "docker build ${local_ref} from ${dockerfile_path}"
    build_args_json="$(profile_build_args "${local_ref}" "${build_args_json}")"
    mapfile -t build_args < <(python3 - "${build_args_json}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1] or "{}")
for k, v in data.items():
    print("--build-arg")
    print(f"{k}={v}")
PY
)
    docker build -t "${local_ref}" "${build_args[@]}" -f "${dockerfile_path}" "$(dirname "${dockerfile_path}")"
    return 0
  fi

  die "image unavailable: ${local_ref}; provide ${tar_path}, allow pull, or set SENSENOVA_U1_ALLOW_IMAGE_BUILD=1"
}

python3 - "${ROOT}/images/runtime-images.json" <<'PY' | while IFS=$'\t' read -r image tar dockerfile build_args; do
import json
import sys
path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)
for item in data["images"]:
    print("\t".join([
        item["image"],
        item["tar"],
        item["dockerfile"],
        json.dumps(item.get("build_args", {}), separators=(",", ":")),
    ]))
PY
  ensure_image "${image}" "${tar}" "${dockerfile}" "${build_args}"
done
