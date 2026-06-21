#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT}/manifests/app-store.json"
INSTALLER_PACKAGE_URL=""
INCLUDE_IMAGE_ARCHIVES=0

usage() {
  cat <<USAGE
usage: $0 [--installer-package-url <https-url>] [--include-image-archives]

Options:
  --installer-package-url <https-url>  URL clients will use to download this package.
  --include-image-archives             Include optional Docker image tar archives under images/.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --installer-package-url)
      INSTALLER_PACKAGE_URL="${2:-}"; shift 2 ;;
    --include-image-archives)
      INCLUDE_IMAGE_ARCHIVES=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[sensenova-u1-package][error] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [[ ! -f "${MANIFEST}" ]]; then
  echo "[sensenova-u1-package][error] missing manifest: ${MANIFEST}" >&2
  exit 1
fi

run_preflight() {
  local scripts=(
    "${ROOT}/scripts/build-package.sh"
    "${ROOT}/scripts/build-runtime-images.sh"
    "${ROOT}/scripts/continue-install.sh"
    "${ROOT}/scripts/install-app.sh"
    "${ROOT}/scripts/install-systemd.sh"
    "${ROOT}/scripts/prepare-runtime-images.sh"
    "${ROOT}/scripts/sensenova-runtime-common.sh"
    "${ROOT}/scripts/start-runtime.sh"
    "${ROOT}/scripts/stop-runtime.sh"
    "${ROOT}/scripts/uninstall-app.sh"
    "${ROOT}/scripts/update-app.sh"
  )
  bash -n "${scripts[@]}"

  env -i PATH="${PATH}" HOME="${HOME:-/tmp}" bash -uc "
    source '${ROOT}/scripts/sensenova-runtime-common.sh'
    sensenova_declared_runtime_image >/dev/null
  "

  python3 - "${ROOT}/Dockerfile.rocm" "${ROOT}/docker-compose.yml" "${ROOT}/python-requirements.lock" "${ROOT}/manifests/model-requirements.json" "${ROOT}/scripts/sensenova-runtime-common.sh" "${ROOT}/../../shared/scripts/docker-registry-auth.sh" <<'PY'
import json
import re
import sys
from pathlib import Path

dockerfile_path, compose_path, python_lock_path, model_requirements_path, runtime_common_path, registry_auth_path = map(Path, sys.argv[1:7])

def dockerfile_json_instruction(path: Path, instruction: str):
    prefix = instruction.upper() + " "
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if line.upper().startswith(prefix):
            payload = line[len(prefix):].strip()
            try:
                return json.loads(payload)
            except json.JSONDecodeError as exc:
                raise SystemExit(f"{instruction} must use JSON array form: {exc}") from exc
    return None

def compose_command(path: Path):
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if not stripped.startswith("command:"):
            continue
        payload = stripped.split(":", 1)[1].strip()
        try:
            return json.loads(payload)
        except json.JSONDecodeError as exc:
            raise SystemExit(f"compose command must use JSON array form: {exc}") from exc
    raise SystemExit("compose command is missing")

def compose_default_image(path: Path):
    pattern = re.compile(r"image:\s*\$\{SENSENOVA_U1_IMAGE:-([^}]+)\}")
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        match = pattern.search(raw_line.strip())
        if match:
            return match.group(1).strip()
    raise SystemExit("compose SENSENOVA_U1_IMAGE default is missing")

def compose_environment_value(path: Path, key: str):
    prefix = key + ":"
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if stripped.startswith(prefix):
            return stripped.split(":", 1)[1].strip().strip("'\"")
    return ""

def compose_build_arg(path: Path, key: str):
    prefix = key + ":"
    in_args = False
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if stripped == "args:":
            in_args = True
            continue
        if in_args and stripped and not raw_line.startswith(" " * 8):
            in_args = False
        if in_args and stripped.startswith(prefix):
            return stripped.split(":", 1)[1].strip().strip("'\"")
    return ""

def validate_python_lock(path: Path):
    if not path.exists():
        raise SystemExit("python-requirements.lock is required for reproducible runtime images")
    locked = []
    versions = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        locked.append(line)
        if "==" not in line and " @ " not in line:
            raise SystemExit(f"python requirement must be exactly pinned: {line}")
        if "==" in line:
            name, version = line.split("==", 1)
            versions[name.strip()] = version.strip()
    if not locked:
        raise SystemExit("python-requirements.lock must contain the verified runtime dependency set")
    expected_versions = {
        "accelerate": "1.10.1",
        "diffusers": "0.36.0",
        "gguf": "0.19.0",
        "huggingface_hub": "0.36.2",
        "numpy": "2.2.6",
        "safetensors": "0.6.2",
        "tokenizers": "0.22.1",
        "transformers": "4.57.1",
    }
    for name, expected in expected_versions.items():
        actual = versions.get(name)
        if actual != expected:
            raise SystemExit(f"python requirement {name} must be pinned to {expected}, got {actual or '<missing>'}")

def validate_runtime_images(path: Path):
    payload = json.loads(path.read_text(encoding="utf-8"))
    images = {str(item.get("id") or ""): item for item in payload.get("images") or []}
    rocm_image = images.get("nas-ai-rocm-base") or {}
    rocm_ref = str(rocm_image.get("image") or "")
    if rocm_ref != "nas-ai-rocm-base:rocm-7.2.1-python3.12.13":
        raise SystemExit(f"SenseNova ROCm base must use rocm-7.2.1-python3.12.13 image, got {rocm_ref or '<missing>'}")
    rocm_args = rocm_image.get("build_args") or {}
    if rocm_args.get("ROCM_RUNTIME_IMAGE") != "rocm/dev-ubuntu-24.04:7.2.1":
        raise SystemExit("SenseNova ROCm base must use rocm/dev-ubuntu-24.04:7.2.1")
    if rocm_args.get("PYTHON_VERSION") != "3.12.13":
        raise SystemExit("SenseNova ROCm base must pin PYTHON_VERSION=3.12.13")
    torch_image = images.get("nas-ai-torch-rocm") or {}
    torch_ref = str(torch_image.get("image") or "")
    if torch_ref != "nas-ai-torch-rocm:torch2.9.1-rocm7.2.1-python3.12.13":
        raise SystemExit(f"SenseNova torch base must use torch2.9.1-rocm7.2.1-python3.12.13 image, got {torch_ref or '<missing>'}")
    build_args = torch_image.get("build_args") or {}
    if build_args.get("NAS_AI_ROCM_BASE_IMAGE") != rocm_ref:
        raise SystemExit("SenseNova torch base build args must use the declared ROCm/Python base")
    if build_args.get("PYTHON_VERSION") != "3.12.13":
        raise SystemExit("SenseNova torch base must pin PYTHON_VERSION=3.12.13")
    expected_torch_wheels = {
        "TORCH_VERSION": "2.9.1+rocm7.2.1.lw.gitff65f5bc",
        "TORCHVISION_VERSION": "0.24.0+rocm7.2.1.gitb919bd0c",
        "TRITON_VERSION": "3.5.1+rocm7.2.1.gita272dfa8",
        "TORCH_WHEEL_URL": "https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/torch-2.9.1%2Brocm7.2.1.lw.gitff65f5bc-cp312-cp312-linux_x86_64.whl",
        "TORCHVISION_WHEEL_URL": "https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/torchvision-0.24.0%2Brocm7.2.1.gitb919bd0c-cp312-cp312-linux_x86_64.whl",
        "TRITON_WHEEL_URL": "https://repo.radeon.com/rocm/manylinux/rocm-rel-7.2.1/triton-3.5.1%2Brocm7.2.1.gita272dfa8-cp312-cp312-linux_x86_64.whl",
        "TORCH_WHEEL_FILE": "torch-2.9.1+rocm7.2.1.lw.gitff65f5bc-cp312-cp312-linux_x86_64.whl",
        "TORCHVISION_WHEEL_FILE": "torchvision-0.24.0+rocm7.2.1.gitb919bd0c-cp312-cp312-linux_x86_64.whl",
        "TRITON_WHEEL_FILE": "triton-3.5.1+rocm7.2.1.gita272dfa8-cp312-cp312-linux_x86_64.whl",
    }
    for name, expected in expected_torch_wheels.items():
        actual = build_args.get(name)
        if actual != expected:
            raise SystemExit(f"SenseNova torch base must pin {name}={expected}, got {actual or '<missing>'}")
    if "TORCHAUDIO_VERSION" in build_args:
        raise SystemExit("SenseNova torch base must not declare torchaudio; image generation runtime does not require it")
    if "TORCHAUDIO_WHEEL_URL" in build_args:
        raise SystemExit("SenseNova torch base must not declare torchaudio wheel; image generation runtime does not require it")
    runtime_image = images.get("nas-ai-sensenova-u1-runtime") or {}
    runtime_args = runtime_image.get("build_args") or {}
    if runtime_args.get("NAS_AI_TORCH_ROCM_IMAGE") != torch_ref:
        raise SystemExit("runtime image build args must use the declared torch base")
    if runtime_args.get("GOPROXY") != "https://goproxy.cn,direct":
        raise SystemExit("runtime image build args must pin GOPROXY=https://goproxy.cn,direct")

def validate_model_requirements(path: Path):
    payload = json.loads(path.read_text(encoding="utf-8"))
    formats = {int(item.get("id") or 0) for item in payload.get("model_formats") or []}
    if not {1, 2}.issubset(formats):
        raise SystemExit("model requirements must declare both direct-gpu(1) and gguf-rocm(2) formats")
    for model in payload.get("models") or []:
        for item in model.get("files") or []:
            role = item.get("role")
            default_revision = str(item.get("default_revision") or "").strip()
            if default_revision in {"main", "master", "latest", "HEAD"}:
                raise SystemExit(f"model requirement role {role} uses floating default_revision={default_revision}")
            if not item.get("require_sha256"):
                raise SystemExit(f"model requirement role {role} must require sha256")

def validate_no_floating_source_defaults(path: Path):
    text = path.read_text(encoding="utf-8")
    floating_markers = (
        "https://github.com/OpenSenseNova/SenseNova-U1/archive/refs/heads/",
        "https://ghfast.top/https://github.com/OpenSenseNova/SenseNova-U1/archive/refs/heads/",
        "BASE_REVISION:-main",
        "GGUF_REVISION:-main",
    )
    for marker in floating_markers:
        if marker in text:
            raise SystemExit(f"runtime source defaults must not contain floating marker: {marker}")

entrypoint = dockerfile_json_instruction(dockerfile_path, "ENTRYPOINT")
command = compose_command(compose_path)
compose_default_image(compose_path)
validate_python_lock(python_lock_path)
validate_model_requirements(model_requirements_path)
validate_no_floating_source_defaults(runtime_common_path)
validate_runtime_images(model_requirements_path.parent.parent / "images" / "runtime-images.json")
if not isinstance(entrypoint, list) or not entrypoint:
    raise SystemExit("Dockerfile ENTRYPOINT must be a non-empty JSON array")
if not isinstance(command, list):
    raise SystemExit("compose command must be a JSON array")
entrypoint_executable = str(entrypoint[0]).strip()
if command and str(command[0]).strip() == entrypoint_executable:
    raise SystemExit("compose command must not repeat the Dockerfile ENTRYPOINT executable")
if "-config" not in [str(item) for item in command]:
    raise SystemExit("compose command must pass the runtime config path")
if compose_environment_value(compose_path, "PYTHONPATH") != "/runtime/SenseNova-U1/src":
    raise SystemExit("compose PYTHONPATH must expose SenseNova-U1 src package")
if compose_build_arg(compose_path, "GOPROXY") != "${NAS_GOPROXY:-https://goproxy.cn,direct}":
    raise SystemExit("compose build args must pass GOPROXY through NAS_GOPROXY with the default proxy")
dockerfile_text = dockerfile_path.read_text(encoding="utf-8")
if 'ARG GOPROXY=https://goproxy.cn,direct' not in dockerfile_text:
    raise SystemExit("Dockerfile must define the default GOPROXY build arg")
if 'GOPROXY="${GOPROXY}" go mod download' not in dockerfile_text:
    raise SystemExit("Dockerfile go mod download must use the GOPROXY build arg")
if "/usr/local/bin/sensenova-python" not in dockerfile_text:
    raise SystemExit("Dockerfile must expose the stable SenseNova Python entrypoint")
for module_name in ("torch", "torchvision", "triton", "transformers", "diffusers", "accelerate", "gguf"):
    if module_name not in dockerfile_text:
        raise SystemExit(f"Dockerfile must verify {module_name} imports at build time")
if 'exec /opt/venv/bin/python3 "$@"' not in dockerfile_text:
    raise SystemExit("Dockerfile must bind the stable SenseNova Python entrypoint to the verified venv")
if "python-requirements.lock" not in dockerfile_text:
    raise SystemExit("Dockerfile must install Python dependencies from python-requirements.lock")
runtime_common_text = runtime_common_path.read_text(encoding="utf-8")
if '"python_bin": "/usr/local/bin/sensenova-python"' not in runtime_common_text:
    raise SystemExit("runtime config must use the stable SenseNova Python entrypoint")
if '"python_bin": "/opt/venv/bin/python"' in runtime_common_text:
    raise SystemExit("runtime config must not depend on the image-internal venv path")
for expected_fragment in (
    '"dtype": os.environ.get("NAS_SENSENOVA_U1_DTYPE", "bfloat16")',
    '"attn_backend": os.environ.get("NAS_SENSENOVA_U1_ATTN_BACKEND", "sdpa")',
    '"vram_mode": os.environ.get("NAS_SENSENOVA_U1_VRAM_MODE", "balanced")',
    '"gpu_dtype": os.environ.get("NAS_SENSENOVA_U1_GPU_DTYPE", "bfloat16")',
):
    if expected_fragment not in runtime_common_text:
        raise SystemExit(f"runtime config default is missing: {expected_fragment}")
if "sensenova_declared_images_available_locally" not in runtime_common_text:
    raise SystemExit("startup must skip registry login when declared images are already local")
registry_auth_text = registry_auth_path.read_text(encoding="utf-8")
if "nas_registry_auth_run_with_timeout 8 docker manifest inspect" not in registry_auth_text:
    raise SystemExit("registry manifest probe must use a short timeout")
for package_name in ("accelerate", "diffusers", "transformers"):
    if re.search(r"pip install[^\n]*\\b" + re.escape(package_name) + r"\\b", dockerfile_text):
        raise SystemExit("Dockerfile must not install floating Python package names directly")
PY

  local go_cache="${GOCACHE:-${TMPDIR:-/tmp}/nas-sensenova-u1-go-cache}"
  mkdir -p "${go_cache}"
  (cd "${ROOT}" && env GOCACHE="${go_cache}" GOWORK=off go test ./internal/runtime)
}

VERSION="$(python3 - "${MANIFEST}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
print(str(data.get("version") or "0").strip() or "0")
PY
)"

run_preflight

python3 - "${MANIFEST}" "${ROOT}/images/runtime-images.json" "${ROOT}/manifests/model-requirements.json" "${ROOT}/docker-compose.yml" <<'PY'
import json
import re
import sys
from pathlib import Path

manifest_path, images_path, requirements_path, compose_path = map(Path, sys.argv[1:5])
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
images = json.loads(images_path.read_text(encoding="utf-8"))
requirements = json.loads(requirements_path.read_text(encoding="utf-8"))
runtime_image = ""
for item in images.get("images") or []:
    if item.get("id") == "nas-ai-sensenova-u1-runtime":
        runtime_image = str(item.get("image") or "").strip()
        runtime_tag = str(item.get("tag") or "").strip()
        build_args = item.get("build_args") or {}
        expected_runtime_image = f"nas-ai-sensenova-u1-runtime:{runtime_tag}"
        if runtime_image != expected_runtime_image:
            raise SystemExit("runtime image name must match runtime image tag")
        image_version = str(build_args.get("RUNTIME_IMAGE_VERSION") or build_args.get("APP_VERSION") or "").strip()
        if image_version and image_version != runtime_tag:
            raise SystemExit("runtime image version build arg must match runtime image tag")
        break
if not runtime_image:
    raise SystemExit("runtime image declaration is missing")
if requirements.get("runtime_image") != runtime_image:
    raise SystemExit("model requirements runtime_image must match runtime image manifest")
compose_image = ""
pattern = re.compile(r"image:\s*\$\{SENSENOVA_U1_IMAGE:-([^}]+)\}")
for raw_line in compose_path.read_text(encoding="utf-8").splitlines():
    match = pattern.search(raw_line.strip())
    if match:
        compose_image = match.group(1).strip()
        break
if compose_image != runtime_image:
    raise SystemExit("docker-compose default runtime image must match runtime image manifest")
artifact_images = {
    str(item.get("dockerImage") or "").strip()
    for item in manifest.get("artifacts") or []
    if item.get("type") == "docker_image_registry"
}
if runtime_image not in artifact_images:
    raise SystemExit("app-store runtime-image artifact must match runtime image manifest")
PY

DIST_DIR="${ROOT}/dist"
PACKAGE_NAME="sensenova-u1-runtime_${VERSION}.tar.gz"
PACKAGED_MANIFEST="${DIST_DIR}/app-store.packaged.json"
STAGING_DIR="${DIST_DIR}/package-staging"
mkdir -p "${DIST_DIR}"
rm -rf "${STAGING_DIR}"
rm -f "${DIST_DIR}/${PACKAGE_NAME}" "${DIST_DIR}/${PACKAGE_NAME}.sha256" "${PACKAGED_MANIFEST}"
mkdir -p "${STAGING_DIR}"

tar_excludes=(
  --exclude="./dist"
  --exclude="./.DS_Store"
  --exclude="._*"
)
if [[ "${INCLUDE_IMAGE_ARCHIVES}" -ne 1 ]]; then
  tar_excludes+=(--exclude="./images/*.tar")
fi

COPYFILE_DISABLE=1 tar \
  "${tar_excludes[@]}" \
  -C "${ROOT}" \
  -cf - \
  . | tar -C "${STAGING_DIR}" -xf -

cp "${ROOT}/../../shared/scripts/docker-registry-auth.sh" "${STAGING_DIR}/scripts/nas-docker-registry-auth.sh"

python3 - "${STAGING_DIR}/manifests/app-store.json" <<'PY'
import json
import sys

manifest_path = sys.argv[1]
with open(manifest_path, "r", encoding="utf-8") as handle:
    manifest = json.load(handle)

component = dict(manifest.get("component") or {})
if "installerPackageSha256" in component:
    component["installerPackageSha256"] = ""
manifest["component"] = component

artifacts = []
for artifact in manifest.get("artifacts") or []:
    item = dict(artifact)
    if item.get("type") == "installer_package":
        item["sha256"] = ""
    artifacts.append(item)
manifest["artifacts"] = artifacts

with open(manifest_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, indent=2, ensure_ascii=False)
    handle.write("\n")
PY

COPYFILE_DISABLE=1 tar \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  -C "${STAGING_DIR}" \
  -czf "${DIST_DIR}/${PACKAGE_NAME}" \
  .

sha256sum "${DIST_DIR}/${PACKAGE_NAME}" >"${DIST_DIR}/${PACKAGE_NAME}.sha256"
SHA256="$(awk '{print $1}' "${DIST_DIR}/${PACKAGE_NAME}.sha256")"

python3 - "${MANIFEST}" "${PACKAGED_MANIFEST}" "${INSTALLER_PACKAGE_URL}" "${SHA256}" "${ROOT}" "${INCLUDE_IMAGE_ARCHIVES}" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

manifest_path, output_path, package_url, package_sha256, root_path, include_image_archives = sys.argv[1:7]
root = Path(root_path)
include_archives = include_image_archives == "1"
with open(manifest_path, "r", encoding="utf-8") as handle:
    manifest = json.load(handle)

component = dict(manifest.get("component") or {})
component["installerPackageSha256"] = package_sha256
component["installerPackageArchiveType"] = int(component.get("installerPackageArchiveType") or 1)
if package_url:
    if not (package_url.startswith("https://") or package_url.startswith("http://")):
        raise SystemExit("installer package url must be http or https")
    component["installerPackageUrl"] = package_url
manifest["component"] = component

artifacts = []
for artifact in manifest.get("artifacts") or []:
    item = dict(artifact)
    if item.get("type") == "installer_package":
        item["sha256"] = package_sha256
        if package_url:
            item["url"] = package_url
    if include_archives and item.get("type") == "docker_image_archive":
        archive_path = str(item.get("archivePath") or "").strip()
        if archive_path:
            path = Path(archive_path)
            if not path.is_absolute():
                path = root / path
            if path.is_file():
                digest = hashlib.sha256()
                with path.open("rb") as handle:
                    for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                        digest.update(chunk)
                item["sha256"] = digest.hexdigest()
    artifacts.append(item)
manifest["artifacts"] = artifacts

with open(output_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, indent=2, ensure_ascii=False)
    handle.write("\n")
PY

echo "${DIST_DIR}/${PACKAGE_NAME}"
echo "${PACKAGED_MANIFEST}"
