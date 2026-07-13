#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(python3 -c 'import json; print(json.load(open("config/install.defaults.json"))["package_version"])')"
REGISTRY="${1:?registry is required}"
docker build -f "$ROOT/docker/Dockerfile.gateway" -t "$REGISTRY/library/nas-smart-home-gateway:$VERSION" "$ROOT"
docker build -f "$ROOT/docker/Dockerfile.node-red" -t "$REGISTRY/library/nas-smart-home-node-red:$VERSION" "$ROOT"
docker push "$REGISTRY/library/nas-smart-home-gateway:$VERSION"
docker push "$REGISTRY/library/nas-smart-home-node-red:$VERSION"
