#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${SENSENOVA_U1_IMAGE_OUT_DIR:-${ROOT}/images}"
SAVE_TAR="${SENSENOVA_U1_SAVE_IMAGE_TAR:-1}"
PLATFORM="linux/amd64"

usage() {
  cat <<USAGE
usage: $0 [--platform <os/arch>] [--out-dir <path>] [--no-save]

Options:
  --platform <os/arch>  Docker target platform (default: linux/amd64).
  --out-dir <path>      Directory for saved docker image tar files.
  --no-save             Build images without writing docker save archives.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --platform)
      PLATFORM="${2:-}"; shift 2 ;;
    --out-dir)
      OUT_DIR="${2:-}"; shift 2 ;;
    --no-save)
      SAVE_TAR=0; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[sensenova-u1-build-images][error] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [[ -z "${PLATFORM}" || "${PLATFORM}" != */* ]]; then
  echo "[sensenova-u1-build-images][error] platform must use os/arch format" >&2
  exit 2
fi

mkdir -p "${OUT_DIR}"

log() { echo "[sensenova-u1-build-images] $*"; }

resolve_dockerfile_path() {
  local dockerfile="$1"
  local candidate
  local search_roots=(
    "${ROOT}"
    "${ROOT}/.."
    "${ROOT}/../.."
    "${ROOT}/../../.."
  )
  for search_root in "${search_roots[@]}"; do
    candidate="${search_root}/${dockerfile}"
    if [[ -f "${candidate}" ]]; then
      cd "$(dirname "${candidate}")" && pwd
      printf '/%s\n' "$(basename "${candidate}")"
      return 0
    fi
    candidate="${search_root}/server-data-service/${dockerfile}"
    if [[ -f "${candidate}" ]]; then
      cd "$(dirname "${candidate}")" && pwd
      printf '/%s\n' "$(basename "${candidate}")"
      return 0
    fi
  done
  return 1
}

python3 - "${ROOT}/images/runtime-images.json" <<'PY' | while IFS=$'\t' read -r image tar dockerfile build_args; do
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
for item in data["images"]:
    print("\t".join([
        item["image"],
        item["tar"],
        item["dockerfile"],
        json.dumps(item.get("build_args", {}), separators=(",", ":")),
    ]))
PY
  resolved_dockerfile=()
  while IFS= read -r line; do
    resolved_dockerfile+=("${line}")
  done < <(resolve_dockerfile_path "${dockerfile}") || {
    echo "[sensenova-u1-build-images][error] Dockerfile missing: ${dockerfile}" >&2
    exit 1
  }
  docker_context="${resolved_dockerfile[0]}"
  dockerfile_path="${docker_context}${resolved_dockerfile[1]}"
  build_args_array=()
  while IFS= read -r line; do
    build_args_array+=("${line}")
  done < <(python3 - "${build_args}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1] or "{}")
for k, v in data.items():
    print("--build-arg")
    print(f"{k}={v}")
PY
)
  log "docker build --platform ${PLATFORM} ${image}"
  docker build --platform "${PLATFORM}" -t "${image}" "${build_args_array[@]}" -f "${dockerfile_path}" "${docker_context}"
  if [[ "${SAVE_TAR}" == "1" ]]; then
    log "docker save ${image} -> ${OUT_DIR}/${tar}"
    docker save "${image}" -o "${OUT_DIR}/${tar}"
  fi
done
