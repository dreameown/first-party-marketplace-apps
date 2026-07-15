#!/usr/bin/env python3
import json
import sys
from pathlib import Path


def render_fragment(defaults: dict) -> dict:
    service_key = defaults["edge_proxy_service_key"]
    return {
        "service_upstreams": {
            service_key: {
                "host": "127.0.0.1",
                "port": int(defaults["home_assistant_port"]),
            }
        },
        "app_proxy": {
            service_key: {
                "surface_mode": 2,
                "response_header_policy": {
                    "frame_embedding": 2,
                },
            }
        },
    }


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: write_edge_proxy.py <install.defaults.json>", file=sys.stderr)
        return 2
    defaults = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    fragment_path = Path(defaults["edge_proxy_fragment_path"])
    fragment_path.parent.mkdir(parents=True, exist_ok=True)
    fragment_path.write_text(json.dumps(render_fragment(defaults), indent=2) + "\n", encoding="utf-8")
    print(str(fragment_path))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
