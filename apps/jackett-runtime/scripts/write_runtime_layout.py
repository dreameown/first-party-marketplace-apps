#!/usr/bin/env python3
import argparse
import json
import uuid
from pathlib import Path


def load_json(path: Path) -> dict:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2, ensure_ascii=False)
        handle.write("\n")


def jackett_server_config(api_key: str, port: int) -> dict:
    return {
        "Port": port,
        "AllowExternal": False,
        "APIKey": api_key,
        "AdminPassword": "",
        "InstanceId": str(uuid.uuid4()),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("defaults_path")
    parser.add_argument("--preserve-api-key", action="store_true")
    args = parser.parse_args()

    defaults = load_json(Path(args.defaults_path))
    install_root = Path(defaults["install_root"])
    state_root = Path(defaults["state_root"])
    adapter_config_file = state_root / "adapter" / "runtime.json"
    jackett_config_dir = state_root / "jackett" / "config"
    jackett_data_dir = state_root / "jackett" / "data"
    jackett_config_file = jackett_config_dir / "Jackett" / "ServerConfig.json"
    compose_output_path = install_root / "generated" / "docker-compose.yml"
    api_key = str(uuid.uuid4())
    if args.preserve_api_key:
        if not jackett_config_file.is_file():
            raise FileNotFoundError(f"missing jackett config for preserve: {jackett_config_file}")
        existing = load_json(jackett_config_file)
        current_key = str(existing.get("APIKey") or "").strip()
        if not current_key:
            raise ValueError(f"jackett config missing APIKey: {jackett_config_file}")
        api_key = current_key

    write_json(
        jackett_config_file,
        jackett_server_config(api_key, int(defaults["jackett_admin_port"])),
    )

    adapter_runtime = {
        "service_name": "jackett-runtime",
        "socket_path": "/run/nas/jackett/runtime.sock",
        "registry_socket_path": "/run/nas/service-registry.sock",
        "jackett_base_url": "http://jackett:9117",
        "jackett_api_key": api_key,
        "indexer_id": "all",
        "search_limit": 20,
        "bubble_template_id": "bt-search.results.v1",
        "bubble_template_version": 1,
    }
    write_json(adapter_config_file, adapter_runtime)

    layout = {
        "compose_output_path": str(compose_output_path),
        "compose_project_name": defaults["compose_project_name"],
        "adapter_image": defaults["adapter_image"],
        "jackett_image": defaults["jackett_image"],
        "adapter_config_file": str(adapter_config_file),
        "jackett_config_dir": str(jackett_config_dir),
        "jackett_data_dir": str(jackett_data_dir),
        "nas_run_dir": "/run/nas",
        "jackett_admin_port": defaults["jackett_admin_port"],
    }
    write_json(state_root / "layout.json", layout)
    print(str(state_root / "layout.json"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
