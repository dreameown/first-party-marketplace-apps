#!/usr/bin/env bash
set -euo pipefail

acquire_runtime_lock() {
  local state_root="$1"
  mkdir -p "$state_root"
  exec 9>"$state_root/runtime.lifecycle.lock"
  flock -x 9
}
