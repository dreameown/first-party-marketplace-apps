#!/usr/bin/env sh
set -eu

listen_port="${1:-}"
socket_path="${2:-}"

if [ -z "${listen_port}" ] || [ -z "${socket_path}" ]; then
  echo "usage: socket-http-proxy <listen-port> <unix-socket-path>" >&2
  exit 2
fi

case "${listen_port}" in
  ''|*[!0-9]*)
    echo "listen port must be numeric" >&2
    exit 2
    ;;
esac

if [ ! -S "${socket_path}" ]; then
  echo "unix socket does not exist: ${socket_path}" >&2
  exit 1
fi

exec socat "TCP-LISTEN:${listen_port},fork,reuseaddr,bind=0.0.0.0" "UNIX-CONNECT:${socket_path}"
