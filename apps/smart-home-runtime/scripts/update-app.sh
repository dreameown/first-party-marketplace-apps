#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE_ROOT="$(cd "${SELF_DIR}/.." && pwd)"
DEFAULTS="${SOURCE_ROOT}/config/install.defaults.json"
INSTALL_ROOT=""

usage() {
  cat <<USAGE
usage: $0 [options]

Options:
  --source-root <path>     installer package root (default: current package)
  --install-root <path>    runtime install root (default: config/install.defaults.json)
  -h, --help               show this help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source-root)
      SOURCE_ROOT="$(cd "${2:-}" && pwd)"
      DEFAULTS="${SOURCE_ROOT}/config/install.defaults.json"
      shift 2
      ;;
    --install-root)
      INSTALL_ROOT="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[smart-home-runtime][error] unknown arg: $1" >&2
      usage
      exit 2
      ;;
  esac
done

if [[ -z "${INSTALL_ROOT}" ]]; then
  INSTALL_ROOT="$(
    python3 - "${DEFAULTS}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["install_root"])
PY
  )"
fi

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "[smart-home-runtime][error] run as root" >&2
  exit 1
fi

[[ -f "${SOURCE_ROOT}/config/install.defaults.json" ]] || { echo "[smart-home-runtime][error] missing config/install.defaults.json under ${SOURCE_ROOT}" >&2; exit 1; }
[[ -x "${SOURCE_ROOT}/scripts/install-systemd.sh" ]] || { echo "[smart-home-runtime][error] missing executable scripts/install-systemd.sh under ${SOURCE_ROOT}" >&2; exit 1; }
[[ -x "${SOURCE_ROOT}/scripts/start-runtime.sh" ]] || { echo "[smart-home-runtime][error] missing executable scripts/start-runtime.sh under ${SOURCE_ROOT}" >&2; exit 1; }

timestamp="$(date -u +"%Y%m%d%H%M%S")"
staging_root="${INSTALL_ROOT}.update.${timestamp}"
backup_root="${INSTALL_ROOT}.backup.${timestamp}"

rollback_install_root() {
  if [[ -d "${backup_root}" ]]; then
    rm -rf "${INSTALL_ROOT}"
    mv "${backup_root}" "${INSTALL_ROOT}"
    "${INSTALL_ROOT}/scripts/install-systemd.sh" || true
    "${INSTALL_ROOT}/scripts/start-runtime.sh" || true
  fi
}

cleanup_staging() {
  rm -rf "${staging_root}"
}
trap cleanup_staging EXIT

rm -rf "${staging_root}"
mkdir -p "${staging_root}" "$(dirname "${INSTALL_ROOT}")"
cp -R "${SOURCE_ROOT}/." "${staging_root}/"
rm -rf "${staging_root}/dist"
if [[ -d "${INSTALL_ROOT}/generated" ]]; then
  rm -rf "${staging_root}/generated"
  cp -R "${INSTALL_ROOT}/generated" "${staging_root}/generated"
fi
chmod +x \
  "${staging_root}/scripts/"*.sh \
  "${staging_root}/scripts/"*.py

if [[ -d "${INSTALL_ROOT}" ]]; then
  rm -rf "${backup_root}"
  mv "${INSTALL_ROOT}" "${backup_root}"
fi
mv "${staging_root}" "${INSTALL_ROOT}"

set +e
"${INSTALL_ROOT}/scripts/install-systemd.sh"
rv=$?
if [[ "${rv}" -eq 0 ]]; then
  "${INSTALL_ROOT}/scripts/start-runtime.sh"
  rv=$?
fi
set -e
if [[ "${rv}" -ne 0 ]]; then
  rollback_install_root
  exit "${rv}"
fi

rm -rf "${backup_root}"
echo "[smart-home-runtime] updated"
