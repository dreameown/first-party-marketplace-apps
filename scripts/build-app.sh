#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ID="${1:-}"
if [[ $# -gt 0 ]]; then
  shift
fi

if [[ -z "${APP_ID}" ]]; then
  echo "usage: $0 <app-id>" >&2
  exit 2
fi

APP_ROOT="${ROOT}/apps/${APP_ID}"
BUILD_SCRIPT="${APP_ROOT}/scripts/build-package.sh"

if [[ ! -x "${BUILD_SCRIPT}" ]]; then
  echo "missing executable build script: ${BUILD_SCRIPT}" >&2
  exit 1
fi

exec "${BUILD_SCRIPT}" "$@"
