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
  --include-image-archives             Include optional Docker image archives in the package.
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
      echo "[jackett-runtime] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

VERSION="$(python3 - "${MANIFEST}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(str(json.load(handle)["version"]).strip())
PY
)"

python3 - "${MANIFEST}" "${ROOT}/config/install.defaults.json" <<'PY'
import json
import sys
from pathlib import Path

manifest_path, defaults_path = map(Path, sys.argv[1:3])
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
defaults = json.loads(defaults_path.read_text(encoding="utf-8"))
version = str(manifest.get("version") or "").strip()
package_version = str(defaults.get("package_version") or "").strip()
adapter_image = str(defaults.get("adapter_image") or "").strip()
if package_version != version:
    raise SystemExit("install.defaults package_version must match app-store version")
if not adapter_image.endswith(f":{version}"):
    raise SystemExit("adapter image tag must match app-store version")
if str(manifest.get("dockerImage") or "").strip() != adapter_image:
    raise SystemExit("top-level dockerImage must match adapter_image")
artifact_images = [
    str(item.get("dockerImage") or "").strip()
    for item in manifest.get("artifacts") or []
    if item.get("id") == "adapter-image"
]
if artifact_images != [adapter_image]:
    raise SystemExit("adapter-image artifact must match adapter_image")
PY

if [[ "${INCLUDE_IMAGE_ARCHIVES}" -eq 1 ]]; then
python3 - "${ROOT}/config/install.defaults.json" "${ROOT}" <<'PY'
import json
import sys
from pathlib import Path

defaults_path = Path(sys.argv[1])
root = Path(sys.argv[2])
with defaults_path.open("r", encoding="utf-8") as handle:
    defaults = json.load(handle)

for item in defaults.get("runtime_image_archives") or []:
    image = str(item.get("image") or "").strip()
    platforms = item.get("platforms") or []
    if not image:
        raise SystemExit("runtime image archive image is required")
    if not platforms:
        raise SystemExit(f"runtime image archive platforms are required for {image}")
    for platform in platforms:
        os_name = str(platform.get("os") or "").strip()
        arch = str(platform.get("arch") or "").strip()
        archive = Path(str(platform.get("archive") or "").strip())
        if not os_name or not arch or not archive:
            raise SystemExit(f"runtime image archive platform is incomplete for {image}")
        archive_path = archive if archive.is_absolute() else root / archive
        if not archive_path.is_file():
            raise SystemExit(f"runtime image archive is missing for {image} {os_name}/{arch}: {archive_path}")
PY
fi

DIST_DIR="${ROOT}/dist"
PACKAGE_NAME="jackett-runtime_${VERSION}.tar.gz"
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
  --exclude="./scripts/__pycache__"
)
if [[ "${INCLUDE_IMAGE_ARCHIVES}" -ne 1 ]]; then
  tar_excludes+=(--exclude="./downloads/images/*.tar")
fi

COPYFILE_DISABLE=1 tar \
  --no-xattrs \
  "${tar_excludes[@]}" \
  -C "${ROOT}" \
  -cf - \
  . | tar --no-xattrs -C "${STAGING_DIR}" -xf -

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

mkdir -p "${STAGING_DIR}/bin"
GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build \
  -trimpath -ldflags="-s -w" \
  -o "${STAGING_DIR}/bin/jackett-adapter-linux-amd64" \
  "${ROOT}/cmd/runtime"
GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build \
  -trimpath -ldflags="-s -w" \
  -o "${STAGING_DIR}/bin/jackett-adapter-linux-arm64" \
  "${ROOT}/cmd/runtime"

COPYFILE_DISABLE=1 tar \
  --no-xattrs \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  -C "${STAGING_DIR}" \
  -czf "${DIST_DIR}/${PACKAGE_NAME}" \
  .

sha256sum "${DIST_DIR}/${PACKAGE_NAME}" >"${DIST_DIR}/${PACKAGE_NAME}.sha256"
SHA256="$(awk '{print $1}' "${DIST_DIR}/${PACKAGE_NAME}.sha256")"

python3 - "${MANIFEST}" "${PACKAGED_MANIFEST}" "${INSTALLER_PACKAGE_URL}" "${SHA256}" <<'PY'
import json
import sys

manifest_path, output_path, package_url, sha256 = sys.argv[1:5]
with open(manifest_path, "r", encoding="utf-8") as handle:
    manifest = json.load(handle)

component = dict(manifest.get("component") or {})
component["installerPackageSha256"] = sha256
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
        item["sha256"] = sha256
        if package_url:
            item["url"] = package_url
    artifacts.append(item)
manifest["artifacts"] = artifacts

with open(output_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, indent=2, ensure_ascii=False)
    handle.write("\n")
PY

echo "${DIST_DIR}/${PACKAGE_NAME}"
echo "${PACKAGED_MANIFEST}"
