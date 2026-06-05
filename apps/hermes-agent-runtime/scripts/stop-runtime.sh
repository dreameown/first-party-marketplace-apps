#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

hermes_resolve_runtime_env
STATE_DIR="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
hermes_compose "${ROOT}" down --remove-orphans
hermes_remove_edge_proxy_fragment
hermes_write_state "${STATE_DIR}" 2 0 8 100 0 "${ROOT}"
