import json
import sys
from pathlib import Path


def render(layout: dict) -> str:
    required = ("runtime_image", "state_root", "ha_port", "node_red_port")
    for key in required:
        if key not in layout or str(layout[key]).strip() == "":
            raise ValueError(f"missing layout field: {key}")
    root = layout["state_root"]
    return f'''services:
  smart-home-runtime:
    image: {layout["runtime_image"]}
    restart: unless-stopped
    volumes:
      - "{root}:/data"
      - "/run/nas:/run/nas"
    ports:
      - "127.0.0.1:{layout["ha_port"]}:8123"
      - "127.0.0.1:{layout["node_red_port"]}:1880"
'''


def main() -> int:
    if len(sys.argv) != 3:
        return 2
    layout = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    output = Path(sys.argv[2])
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(render(layout), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
