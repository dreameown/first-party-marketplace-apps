#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SELF_DIR}/.." && pwd)"
INSTALL_ROOT="${ROOT}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source-root)
      shift 2 ;;
    --install-root)
      INSTALL_ROOT="${2:-}"; shift 2 ;;
    -h|--help)
      echo "usage: $0 [--install-root <path>]"
      exit 0 ;;
    *)
      echo "[hermes-agent-runtime][error] unknown arg: $1" >&2
      exit 2 ;;
  esac
done

ROOT="$(cd "${INSTALL_ROOT}" && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

hermes_resolve_runtime_env
STATE_DIR="${HERMES_STATE_DIR:-${HERMES_DEFAULT_STATE_DIR}}"
PREPARE_LOG="${STATE_DIR}/prepare-runtime.log"
mkdir -p "${STATE_DIR}"
hermes_write_state "${STATE_DIR}" 3 0 6 70 0 "${ROOT}"

if pgrep -f "${ROOT}/scripts/prepare-runtime.sh" >/dev/null 2>&1; then
  hermes_log "runtime preparation already running"
  exit 0
fi

hermes_log "start runtime preparation in background"
nohup "${ROOT}/scripts/prepare-runtime.sh" >>"${PREPARE_LOG}" 2>&1 &
