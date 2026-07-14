#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(python3 -c 'import json; print(json.load(open("config/install.defaults.json"))["package_version"])')"
DIST="$ROOT/dist"
mkdir -p "$DIST"
rm -f "$DIST/smart-home-runtime_${VERSION}.tar.gz" "$DIST/smart-home-runtime_${VERSION}.tar.gz.sha256"
COPYFILE_DISABLE=1 tar --no-xattrs --exclude='./dist' --exclude='./.DS_Store' --exclude='._*' --exclude='./scripts/__pycache__' --exclude='./scripts/test_*.py' -C "$ROOT" -czf "$DIST/smart-home-runtime_${VERSION}.tar.gz" .
sha256sum "$DIST/smart-home-runtime_${VERSION}.tar.gz" > "$DIST/smart-home-runtime_${VERSION}.tar.gz.sha256"
SHA256="$(awk '{print $1}' "$DIST/smart-home-runtime_${VERSION}.tar.gz.sha256")"
python3 - "$ROOT/manifests/app-store.json" "$DIST/app-store.packaged.json" "$SHA256" <<'PY'
import json
import sys

source, destination, checksum = sys.argv[1:]
manifest = json.load(open(source, encoding="utf-8"))
component = manifest["component"].copy()
component["installerPackageSha256"] = checksum
manifest["component"] = component
manifest["artifacts"] = [
    {**item, "sha256": checksum} if item.get("type") == "installer_package" else item
    for item in manifest.get("artifacts", [])
]
json.dump(manifest, open(destination, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
open(destination, "a", encoding="utf-8").write("\n")
PY
echo "$DIST/smart-home-runtime_${VERSION}.tar.gz"
echo "$DIST/app-store.packaged.json"
