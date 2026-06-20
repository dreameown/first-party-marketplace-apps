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

VERSION="$(python3 - "${MANIFEST}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    data = json.load(f)
print(str(data.get("version") or "0").strip() or "0")
PY
)"

python3 - "${MANIFEST}" "${ROOT}/images/runtime-images.json" "${ROOT}/manifests/model-requirements.json" <<'PY'
import json
import sys
from pathlib import Path

manifest_path, images_path, requirements_path = map(Path, sys.argv[1:4])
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
        if build_args.get("APP_VERSION") != runtime_tag:
            raise SystemExit("runtime image APP_VERSION build arg must match runtime image tag")
        break
if not runtime_image:
    raise SystemExit("runtime image declaration is missing")
if requirements.get("runtime_image") != runtime_image:
    raise SystemExit("model requirements runtime_image must match runtime image manifest")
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
