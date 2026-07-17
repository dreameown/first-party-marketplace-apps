#!/bin/sh
set -eu
mkdir -p /data/home-assistant/custom_components /data/node-red /run/nas/smart-home
if [ -d /opt/nexusgen/home-assistant/custom_components/hacs ] && [ ! -e /data/home-assistant/custom_components/hacs ]; then
  cp -a /opt/nexusgen/home-assistant/custom_components/hacs /data/home-assistant/custom_components/hacs
fi
test -f /data/gateway-runtime.json || { echo 'missing gateway runtime configuration' >&2; exit 1; }
exec /usr/bin/supervisord -c /etc/supervisord.conf
