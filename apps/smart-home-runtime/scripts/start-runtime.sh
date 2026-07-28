#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULTS="$ROOT/config/install.defaults.json"
STATE="$(python3 -c 'import json; print(json.load(open("'$DEFAULTS'"))["state_root"])')"
GENERATED_DIR="$ROOT/generated"
COMPOSE_FILE="$GENERATED_DIR/docker-compose.yml"
source "$ROOT/scripts/runtime-lock.sh"
acquire_runtime_lock "$STATE"
mkdir -p "$GENERATED_DIR"
python3 - "$DEFAULTS" "$STATE" "$COMPOSE_FILE" <<'PY'
import json, os, secrets, sys
defaults, state, compose = sys.argv[1:]
data=json.load(open(defaults))
os.makedirs(state, exist_ok=True)
secret_path=f"{state}/runtime-secret.json"
try: secret=json.load(open(secret_path))["runtime_secret"]
except FileNotFoundError:
    secret=secrets.token_urlsafe(32)
    json.dump({"runtime_secret":secret},open(secret_path,"w"))
layout={"runtime_image":data["runtime_image"],"state_root":state,"ha_port":data["home_assistant_port"],"node_red_port":data["node_red_port"]}
json.dump({"service_name":"nas-smart-home-runtime","socket_path":"/run/nas/smart-home/runtime.sock","runtime_secret":secret,"ha_mcp_endpoint":"http://ha-mcp:8000/mcp"},open(f"{state}/gateway-runtime.json","w"))
json.dump({"gatewayUrl":"http://gateway:39090","runtimeSecret":secret},open(f"{state}/node-red-runtime.json","w"))
json.dump(layout,open(f"{state}/layout.json","w"))
env_path=f"{state}/home-assistant-mcp.env"
if not __import__("os").path.exists(env_path):
    open(env_path,"w").write(f'HOMEASSISTANT_URL="{data.get("home_assistant_mcp_url","http://127.0.0.1:8123")}"\nHOMEASSISTANT_TOKEN=""\n')
print(json.dumps(layout))
PY
python3 "$ROOT/scripts/render_compose.py" "$STATE/layout.json" "$COMPOSE_FILE"
python3 "$ROOT/scripts/write_edge_proxy.py" "$DEFAULTS"
PROJECT="$(python3 -c 'import json; print(json.load(open("'$DEFAULTS'"))["compose_project_name"])')"
docker compose -p "$PROJECT" -f "$COMPOSE_FILE" up -d --remove-orphans
