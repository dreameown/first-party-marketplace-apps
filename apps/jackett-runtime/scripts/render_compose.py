#!/usr/bin/env python3
import json
import sys
from pathlib import Path


def load_json(path: Path) -> dict:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def render_timezone_environment(layout: dict) -> str:
    timezone = str(layout.get("timezone") or "Asia/Shanghai").strip() or "Asia/Shanghai"
    return f"""    environment:
      TZ: {timezone}
"""


def render_timezone_mounts(layout: dict) -> str:
    files = layout.get("host_timezone_files")
    if not isinstance(files, dict):
        return ""
    mounts = []
    localtime = str(files.get("localtime") or "").strip()
    timezone = str(files.get("timezone") or "").strip()
    if localtime:
        mounts.append(
            f"""      - type: bind
        source: {localtime}
        target: /etc/localtime
        read_only: true"""
        )
    if timezone:
        mounts.append(
            f"""      - type: bind
        source: {timezone}
        target: /etc/timezone
        read_only: true"""
        )
    if not mounts:
        return ""
    return "\n".join(mounts) + "\n"


def render(layout: dict) -> str:
    required = [
        "compose_output_path",
        "compose_project_name",
        "adapter_image",
        "jackett_image",
        "adapter_config_file",
        "jackett_config_dir",
        "adapter_jackett_config_dir",
        "jackett_data_dir",
        "nas_run_dir",
        "jackett_admin_port",
    ]
    for key in required:
        value = layout.get(key)
        if value is None or str(value).strip() == "":
            raise ValueError(f"layout field is required: {key}")

    timezone_environment = render_timezone_environment(layout)
    timezone_mounts = render_timezone_mounts(layout)

    return f"""services:
  jackett:
    image: {layout["jackett_image"]}
    container_name: {layout["compose_project_name"]}-jackett
    restart: unless-stopped
    user: "0:0"
{timezone_environment.rstrip()}
    volumes:
{timezone_mounts.rstrip()}
      - type: bind
        source: {layout["jackett_config_dir"]}
        target: /config
      - type: bind
        source: {layout["jackett_data_dir"]}
        target: /downloads
    ports:
      - "127.0.0.1:{layout["jackett_admin_port"]}:9117"

  jackett-adapter:
    image: {layout["adapter_image"]}
    container_name: {layout["compose_project_name"]}-adapter
    restart: unless-stopped
    depends_on:
      - jackett
{timezone_environment.rstrip()}
    command: ["/jackett-adapter", "-config", "/config/runtime.json"]
    volumes:
{timezone_mounts.rstrip()}
      - type: bind
        source: {layout["adapter_config_file"]}
        target: /config/runtime.json
        read_only: true
      - type: bind
        source: {layout["jackett_config_dir"]}
        target: {layout["adapter_jackett_config_dir"]}
        read_only: true
      - type: bind
        source: {layout["nas_run_dir"]}
        target: /run/nas
"""


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: render_compose.py <layout.json>", file=sys.stderr)
        return 2
    layout_path = Path(sys.argv[1])
    layout = load_json(layout_path)
    output_path = Path(layout["compose_output_path"])
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(render(layout), encoding="utf-8")
    print(str(output_path))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
