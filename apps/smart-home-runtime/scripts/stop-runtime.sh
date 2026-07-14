#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="$ROOT/config/install.defaults.json"
STATE="$(python3 -c 'import json; print(json.load(open("'$DEFAULTS'"))["state_root"])')"
PROJECT="$(python3 -c 'import json; print(json.load(open("'$DEFAULTS'"))["compose_project_name"])')"
source "$ROOT/scripts/runtime-lock.sh"
acquire_runtime_lock "$STATE"
docker compose -p "$PROJECT" -f "$ROOT/generated/docker-compose.yml" down
