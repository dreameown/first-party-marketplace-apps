#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ID="${1:-}"
PROFILE_NAME="${2:-local-app-broker.json}"

if [[ -z "${APP_ID}" ]]; then
  echo "usage: $0 <app-id> [profile-json]" >&2
  exit 2
fi

case "${PROFILE_NAME}" in
  */*|*..*)
    echo "profile-json must be a file name under apps/<app-id>/dev" >&2
    exit 2
    ;;
esac

CONFIG_PATH="${ROOT}/apps/${APP_ID}/dev/${PROFILE_NAME}"
if [[ ! -f "${CONFIG_PATH}" ]]; then
  echo "missing dev profile: ${CONFIG_PATH}" >&2
  exit 1
fi

echo "[marketplace-dev] app=${APP_ID}"
echo "[marketplace-dev] profile=${CONFIG_PATH}"
exec "${ROOT}/scripts/run-local-broker.sh" "${CONFIG_PATH}"
