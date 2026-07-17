#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["package_version"])' "$ROOT/config/install.defaults.json")"
REGISTRY="${1:?registry is required}"
docker build -f "$ROOT/docker/Dockerfile.runtime" -t "$REGISTRY/library/nas-smart-home-runtime:$VERSION" "$ROOT"
docker push "$REGISTRY/library/nas-smart-home-runtime:$VERSION"
