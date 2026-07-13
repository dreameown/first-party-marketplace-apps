#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(python3 -c 'import json; print(json.load(open("config/install.defaults.json"))["package_version"])')"
DIST="$ROOT/dist"
mkdir -p "$DIST"
rm -f "$DIST/smart-home-runtime_${VERSION}.tar.gz" "$DIST/smart-home-runtime_${VERSION}.tar.gz.sha256"
COPYFILE_DISABLE=1 tar --no-xattrs --exclude='./dist' --exclude='./.DS_Store' --exclude='._*' -C "$ROOT" -czf "$DIST/smart-home-runtime_${VERSION}.tar.gz" .
sha256sum "$DIST/smart-home-runtime_${VERSION}.tar.gz" > "$DIST/smart-home-runtime_${VERSION}.tar.gz.sha256"
echo "$DIST/smart-home-runtime_${VERSION}.tar.gz"
