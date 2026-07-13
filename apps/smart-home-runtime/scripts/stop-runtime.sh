#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="$ROOT/config/install.defaults.json"
PROJECT="$(python3 -c 'import json; print(json.load(open("'$DEFAULTS'"))["compose_project_name"])')"
docker compose -p "$PROJECT" -f "$ROOT/generated/docker-compose.yml" down
