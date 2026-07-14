#!/bin/sh
set -eu

CONFIG_FILE="${HOMEASSISTANT_MCP_ENV_FILE:-/data/home-assistant-mcp.env}"
STATUS_FILE="${HOMEASSISTANT_MCP_STATUS_FILE:-/data/home-assistant-mcp.status.json}"
DEFAULT_URL="${HOMEASSISTANT_URL:-http://127.0.0.1:8123}"

write_status() {
  state="$1"
  reason="$2"
  tmp="${STATUS_FILE}.tmp"
  mkdir -p "$(dirname "$STATUS_FILE")"
  printf '{"status":%s,"reason":"%s","homeAssistantUrl":"%s"}\n' "$state" "$reason" "${HOMEASSISTANT_URL:-$DEFAULT_URL}" > "$tmp"
  mv "$tmp" "$STATUS_FILE"
}

while :; do
  HOMEASSISTANT_URL="$DEFAULT_URL"
  HOMEASSISTANT_TOKEN="${HOMEASSISTANT_TOKEN:-}"
  if [ -f "$CONFIG_FILE" ]; then
    # shellcheck disable=SC1090
    . "$CONFIG_FILE"
  fi
  export HOMEASSISTANT_URL
  export HOMEASSISTANT_TOKEN

  if [ -n "${HOMEASSISTANT_TOKEN:-}" ]; then
    write_status 1 "configured"
    exec ha-mcp
  fi

  write_status 2 "missing_homeassistant_token"
  sleep 15
done
