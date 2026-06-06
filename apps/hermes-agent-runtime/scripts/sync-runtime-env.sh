#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

hermes_resolve_runtime_env
STATE_DIR="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
hermes_write_state "${STATE_DIR}" 3 0 6 70 0 "${ROOT}"
