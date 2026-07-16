#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["package_version"])' "$ROOT/config/install.defaults.json")"
PACKAGE_URL="${1:-}"
if [[ "${PACKAGE_URL}" == "--installer-package-url" ]]; then
  PACKAGE_URL="${2:-}"
fi
if [[ -z "${PACKAGE_URL}" ]]; then
  PACKAGE_URL="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["component"]["installerPackageUrl"])' "$ROOT/manifests/app-store.json")"
fi
DIST="$ROOT/dist"
mkdir -p "$DIST"
ARCHIVE="$DIST/smart-home-runtime_${VERSION}.tar.gz"
ARCHIVE_STAGING="$(mktemp "$DIST/.smart-home-runtime_${VERSION}.tar.gz.XXXXXX")"
TAR_STAGING="$(mktemp "$DIST/.smart-home-runtime_${VERSION}.tar.XXXXXX")"
cleanup_staging() {
  rm -f "$ARCHIVE_STAGING" "$TAR_STAGING"
}
trap cleanup_staging EXIT
python3 - "$ROOT/manifests/app-store.json" "$ROOT/config/install.defaults.json" "$PACKAGE_URL" <<'PY'
import json
import sys
from pathlib import Path
from urllib.parse import urlparse

manifest_path, defaults_path, package_url = sys.argv[1:]
manifest_path = Path(manifest_path)
manifest = json.load(open(manifest_path, encoding="utf-8"))
defaults = json.load(open(defaults_path, encoding="utf-8"))

version = str(manifest.get("version") or "").strip()
package_version = str(defaults.get("package_version") or "").strip()
runtime_image = str(defaults.get("runtime_image") or "").strip()
component = manifest.get("component") or {}
artifact_images = [
    str(item.get("dockerImage") or "").strip()
    for item in manifest.get("artifacts") or []
    if item.get("type") == "docker_image_registry"
]
lifecycle_fields = (
    "installScript",
    "continueScript",
    "startScript",
    "updateScript",
    "stopScript",
    "uninstallScript",
)

if not version:
    raise SystemExit("manifest.version is required")
if package_version != version:
    raise SystemExit("install.defaults package_version must match app-store version")
if component.get("installerPackageVersion") != version:
    raise SystemExit("component installerPackageVersion must match app-store version")
parsed_package_url = urlparse(package_url)
if parsed_package_url.scheme not in {"http", "https"} or not parsed_package_url.netloc:
    raise SystemExit("installer package URL must be an absolute http(s) URL")
if Path(parsed_package_url.path).name != f"smart-home-runtime_{version}.tar.gz":
    raise SystemExit("installer package URL must end with the versioned package file name")
if not parsed_package_url.path.startswith("/smart-home-runtime/"):
    raise SystemExit("installer package URL must be under /smart-home-runtime/")
if "/home-assistant-runtime/" in parsed_package_url.path:
    raise SystemExit("installer package URL must not use the legacy home-assistant-runtime namespace")
if str(component.get("installerPackageSha256") or "").strip():
    raise SystemExit("source manifest installerPackageSha256 must stay empty; publish dist/app-store.packaged.json")
digest = runtime_image.rpartition("@sha256:")[2]
if len(digest) != 64 or any(character not in "0123456789abcdef" for character in digest):
    raise SystemExit("runtime_image must be pinned with @sha256:<digest>")
if manifest.get("dockerImage") != runtime_image:
    raise SystemExit("top-level dockerImage must match install.defaults runtime_image")
if runtime_image not in artifact_images:
    raise SystemExit("runtime-image artifact dockerImage must match install.defaults runtime_image")
for field in lifecycle_fields:
    relative_path = str(component.get(field) or "").strip()
    if not relative_path:
        raise SystemExit(f"component.{field} is required")
    if relative_path.startswith("/") or ".." in relative_path.split("/"):
        raise SystemExit(f"component.{field} must be a package-relative path")
    if not (manifest_path.parent.parent / relative_path).is_file():
        raise SystemExit(f"component.{field} does not exist in the package source")
PY
COPYFILE_DISABLE=1 tar --no-xattrs \
  --exclude='./dist' \
  --exclude='./.DS_Store' \
  --exclude='._*' \
  --exclude='*/__pycache__' \
  --exclude='*.pyc' \
  --exclude='*_test.go' \
  --exclude='*.test.js' \
  --exclude='*/test' \
  --exclude='*/test/*' \
  --exclude='./scripts/test_*.py' \
  -C "$ROOT" -cf "$TAR_STAGING" .
gzip -n -c "$TAR_STAGING" > "$ARCHIVE_STAGING"
mv -f "$ARCHIVE_STAGING" "$ARCHIVE"
python3 - "$ROOT/manifests/app-store.json" "$DIST/smart-home-runtime_${VERSION}.tar.gz" <<'PY'
import json
import tarfile
import sys

manifest_path, archive_path = sys.argv[1:]
manifest = json.load(open(manifest_path, encoding="utf-8"))
component = manifest["component"]
with tarfile.open(archive_path, "r:gz") as archive:
    package_entries = set(archive.getnames())
for field in ("installScript", "continueScript", "startScript", "updateScript", "stopScript", "uninstallScript"):
    relative_path = component[field]
    if f"./{relative_path}" not in package_entries:
        raise SystemExit(f"component.{field} is missing from the installer archive")
for entry in package_entries:
    normalized = entry.lstrip("./")
    parts = normalized.split("/")
    if (
        normalized.endswith("_test.go")
        or normalized.endswith(".test.js")
        or "__pycache__" in parts
        or "test" in parts
        or normalized.endswith(".pyc")
    ):
        raise SystemExit(f"test artifact must not be included in installer archive: {entry}")
PY
sha256sum "$ARCHIVE" > "$DIST/smart-home-runtime_${VERSION}.tar.gz.sha256"
SHA256="$(awk '{print $1}' "$DIST/smart-home-runtime_${VERSION}.tar.gz.sha256")"
python3 - "$ROOT/manifests/app-store.json" "$DIST/app-store.packaged.json" "$SHA256" "$PACKAGE_URL" <<'PY'
import json
import sys

source, destination, checksum, package_url = sys.argv[1:]
manifest = json.load(open(source, encoding="utf-8"))
component = manifest["component"].copy()
component["installerPackageUrl"] = package_url
component["installerPackageSha256"] = checksum
component["installerPackageVersion"] = manifest["version"]
component["installerPackageArchiveType"] = int(component.get("installerPackageArchiveType") or 1)
manifest["component"] = component
installer = {
    "id": "installer-package",
    "type": "installer_package",
    "componentId": manifest["id"],
    "platform": "linux",
    "url": package_url,
    "sha256": checksum,
    "required": True,
    "metadata": {
        "version": manifest["version"],
        "archiveType": component["installerPackageArchiveType"],
    },
}
artifacts = [item for item in manifest.get("artifacts", []) if item.get("type") != "installer_package"]
manifest["artifacts"] = [installer, *artifacts]
json.dump(manifest, open(destination, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
open(destination, "a", encoding="utf-8").write("\n")
PY
echo "$ARCHIVE"
echo "$DIST/app-store.packaged.json"
