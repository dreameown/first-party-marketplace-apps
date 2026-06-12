#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG_PATH="${1:-}"

if [[ -z "${CONFIG_PATH}" ]]; then
  echo "usage: $0 <local-app-broker.json>" >&2
  exit 2
fi

exec python3 "${ROOT}/devkit/local-broker/local_broker.py" --config "${CONFIG_PATH}"
