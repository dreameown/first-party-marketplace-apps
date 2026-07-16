#!/usr/bin/env python3
import json
import sys
from pathlib import Path


def render_fragment(defaults: dict) -> dict:
    return {}


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: write_edge_proxy.py <install.defaults.json>", file=sys.stderr)
        return 2
    defaults = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    fragment_path = Path(defaults["edge_proxy_fragment_path"])
    if fragment_path.exists():
        fragment_path.unlink()
    print(str(fragment_path))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
