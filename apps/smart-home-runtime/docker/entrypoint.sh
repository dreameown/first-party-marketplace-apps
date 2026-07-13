#!/bin/sh
set -eu
mkdir -p /data/home-assistant /data/node-red /run/nas/smart-home
test -f /data/gateway-runtime.json || { echo 'missing gateway runtime configuration' >&2; exit 1; }
exec /usr/bin/supervisord -c /etc/supervisord.conf
