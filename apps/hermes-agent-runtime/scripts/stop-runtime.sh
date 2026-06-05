#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=hermes-runtime-common.sh
source "${ROOT}/scripts/hermes-runtime-common.sh"

hermes_resolve_runtime_env
hermes_compose "${ROOT}" down --remove-orphans
hermes_remove_edge_proxy_fragment
