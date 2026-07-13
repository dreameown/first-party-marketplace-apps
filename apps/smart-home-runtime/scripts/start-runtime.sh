#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="$ROOT/config/install.defaults.json"
STATE="$(python3 -c 'import json; print(json.load(open("'$DEFAULTS'"))["state_root"])')"
mkdir -p "$STATE"
python3 - "$DEFAULTS" "$STATE" "$ROOT/generated/docker-compose.yml" <<'PY'
import json, secrets, sys
defaults, state, compose = sys.argv[1:]
data=json.load(open(defaults))
secret_path=f"{state}/runtime-secret.json"
try: secret=json.load(open(secret_path))["runtime_secret"]
except FileNotFoundError:
    secret=secrets.token_urlsafe(32)
    json.dump({"runtime_secret":secret},open(secret_path,"w"))
layout={"gateway_image":data["gateway_image"],"home_assistant_image":data["home_assistant_image"],"node_red_image":data["node_red_image"],"ha_mcp_image":data["ha_mcp_image"],"state_root":state,"ha_port":data["home_assistant_port"],"node_red_port":data["node_red_port"]}
json.dump({"service_name":"nas-smart-home-runtime","socket_path":"/run/nas/smart-home/runtime.sock","runtime_secret":secret,"ha_mcp_endpoint":"http://ha-mcp:8000/mcp"},open(f"{state}/gateway-runtime.json","w"))
json.dump({"gatewayUrl":"http://gateway:39090","runtimeSecret":secret},open(f"{state}/node-red-runtime.json","w"))
json.dump(layout,open(f"{state}/layout.json","w"))
print(json.dumps(layout))
PY
python3 "$ROOT/scripts/render_compose.py" "$STATE/layout.json" "$ROOT/generated/docker-compose.yml"
PROJECT="$(python3 -c 'import json; print(json.load(open("'$DEFAULTS'"))["compose_project_name"])')"
docker compose -p "$PROJECT" -f "$ROOT/generated/docker-compose.yml" up -d --remove-orphans
