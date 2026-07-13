import json
import sys
from pathlib import Path


def render(layout: dict) -> str:
    required = ("gateway_image", "home_assistant_image", "node_red_image", "ha_mcp_image", "state_root", "ha_port", "node_red_port")
    for key in required:
        if key not in layout or str(layout[key]).strip() == "":
            raise ValueError(f"missing layout field: {key}")
    root = layout["state_root"]
    return f'''services:
  home-assistant:
    image: {layout["home_assistant_image"]}
    restart: unless-stopped
    volumes:
      - "{root}/home-assistant:/config"
    ports:
      - "127.0.0.1:{layout["ha_port"]}:8123"
    networks: [smart-home]

  node-red:
    image: {layout["node_red_image"]}
    restart: unless-stopped
    volumes:
      - "{root}/node-red:/data"
      - "{root}/node-red-runtime.json:/run/nas/smart-home/node-red.json:ro"
    ports:
      - "127.0.0.1:{layout["node_red_port"]}:1880"
    networks: [smart-home]

  ha-mcp:
    image: {layout["ha_mcp_image"]}
    restart: unless-stopped
    volumes:
      - "{root}/ha-mcp.json:/config/runtime.json:ro"
    networks: [smart-home]

  gateway:
    image: {layout["gateway_image"]}
    restart: unless-stopped
    command: ["/smart-home-gateway", "-config", "/config/runtime.json"]
    volumes:
      - "{root}/gateway-runtime.json:/config/runtime.json:ro"
      - "/run/nas:/run/nas"
    networks: [smart-home]

networks:
  smart-home:
    name: nas-smart-home
    internal: true
'''


def main() -> int:
    if len(sys.argv) != 3:
        return 2
    layout = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    Path(sys.argv[2]).write_text(render(layout), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
