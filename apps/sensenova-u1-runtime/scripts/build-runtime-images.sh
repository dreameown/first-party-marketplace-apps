#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${SENSENOVA_U1_IMAGE_OUT_DIR:-${ROOT}/images}"
SAVE_TAR="${SENSENOVA_U1_SAVE_IMAGE_TAR:-1}"

mkdir -p "${OUT_DIR}"

log() { echo "[sensenova-u1-build-images] $*"; }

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
  dockerfile_path="${ROOT}/${dockerfile}"
  [[ -f "${dockerfile_path}" ]] || dockerfile_path="${ROOT}/../${dockerfile}"
  [[ -f "${dockerfile_path}" ]] || {
    echo "[sensenova-u1-build-images][error] Dockerfile missing: ${dockerfile}" >&2
    exit 1
  }
  mapfile -t build_args_array < <(python3 - "${build_args}" <<'PY'
import json
import sys
data = json.loads(sys.argv[1] or "{}")
for k, v in data.items():
    print("--build-arg")
    print(f"{k}={v}")
PY
)
  log "docker build ${image}"
  docker build -t "${image}" "${build_args_array[@]}" -f "${dockerfile_path}" "$(dirname "${dockerfile_path}")"
  if [[ "${SAVE_TAR}" == "1" ]]; then
    log "docker save ${image} -> ${OUT_DIR}/${tar}"
    docker save "${image}" -o "${OUT_DIR}/${tar}"
  fi
done
