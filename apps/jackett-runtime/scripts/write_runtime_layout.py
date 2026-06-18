#!/usr/bin/env python3
import argparse
import json
import uuid
from pathlib import Path


def load_json(path: Path) -> dict:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def load_optional_json(path: Path) -> dict:
    if not path.is_file():
        return {}
    return load_json(path)


def write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2, ensure_ascii=False)
        handle.write("\n")


def parse_env_file(path: Path) -> dict[str, str]:
    if not path.is_file():
        return {}
    result: dict[str, str] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if key:
            result[key] = value.strip().strip("'\"")
    return result


def is_safe_timezone_char(value: str) -> bool:
    return value.isalnum() or value in {"/", "_", "-", "+"}


def normalize_timezone(raw: object) -> str:
    value = str(raw or "").strip()
    if not value or value.startswith("/") or ".." in value:
        return "Asia/Shanghai"
    if any(not is_safe_timezone_char(ch) for ch in value):
        return "Asia/Shanghai"
    return value


def host_timezone() -> str:
    nas_env = parse_env_file(Path("/etc/nas/nas.env"))
    if nas_env.get("NAS_TIMEZONE"):
        return normalize_timezone(nas_env["NAS_TIMEZONE"])
    timezone_file = Path("/etc/timezone")
    if timezone_file.is_file():
        first_line = timezone_file.read_text(encoding="utf-8", errors="ignore").splitlines()
        if first_line:
            return normalize_timezone(first_line[0])
    localtime = Path("/etc/localtime")
    try:
        target = localtime.resolve()
    except OSError:
        target = Path()
    marker = "/zoneinfo/"
    text = str(target)
    if marker in text:
        return normalize_timezone(text.split(marker, 1)[1])
    return "Asia/Shanghai"


def existing_host_timezone_files() -> dict[str, str]:
    files: dict[str, str] = {}
    localtime = Path("/etc/localtime")
    timezone_file = Path("/etc/timezone")
    if localtime.exists():
        files["localtime"] = str(localtime)
    if timezone_file.is_file():
        files["timezone"] = str(timezone_file)
    return files


def normalize_base_path(raw: object) -> str:
    value = str(raw or "").strip()
    if not value:
        return ""
    if not value.startswith("/"):
        value = f"/{value}"
    return value.rstrip("/")


def join_url_path(base_url: str, path: str) -> str:
    normalized_path = normalize_base_path(path)
    return f"{base_url.rstrip('/')}{normalized_path}" if normalized_path else base_url.rstrip("/")


def jackett_server_config(existing: dict, api_key: str, port: int, base_path: str) -> dict:
    config = dict(existing)
    config.update({
        "Port": port,
        "AllowExternal": True,
        "APIKey": api_key,
    })
    if "AdminPassword" not in config:
        config["AdminPassword"] = ""
    if not str(config.get("InstanceId") or "").strip():
        config["InstanceId"] = str(uuid.uuid4())
    if base_path:
        config["BasePathOverride"] = base_path
    else:
        config.pop("BasePathOverride", None)
    return config


def resolve_jackett_api_key(config_file: Path) -> tuple[str, dict]:
    if not config_file.is_file():
        return str(uuid.uuid4()), {}
    existing = load_json(config_file)
    current_key = str(existing.get("APIKey") or "").strip()
    if current_key:
        return current_key, existing
    return str(uuid.uuid4()), existing


def split_platform(raw: object) -> tuple[str, str]:
    value = str(raw or "").strip()
    parts = value.split("/", 1)
    if len(parts) != 2:
        return "", ""
    return parts[0].strip(), parts[1].strip()


def prepared_archive_index(payload: dict) -> dict[tuple[str, str, str], str]:
    index: dict[tuple[str, str, str], str] = {}
    artifacts = payload.get("artifacts")
    if not isinstance(artifacts, list):
        return index
    for artifact in artifacts:
        if not isinstance(artifact, dict):
            continue
        docker_image = str(artifact.get("dockerImage") or "").strip()
        archive_path = str(artifact.get("archivePath") or "").strip()
        os_name, arch = split_platform(artifact.get("platform"))
        if docker_image and archive_path and os_name and arch:
            index[(docker_image, os_name, arch)] = archive_path
    return index


def runtime_image_archives(defaults: dict, prepared_payload: dict) -> list:
    archives = defaults.get("runtime_image_archives") or []
    if not isinstance(archives, list):
        return []
    prepared = prepared_archive_index(prepared_payload)
    if not prepared:
        return archives
    result = []
    for item in archives:
        if not isinstance(item, dict):
            continue
        next_item = dict(item)
        image = str(next_item.get("image") or "").strip()
        platforms = next_item.get("platforms") or []
        if isinstance(platforms, list):
            next_platforms = []
            for platform in platforms:
                if not isinstance(platform, dict):
                    continue
                next_platform = dict(platform)
                key = (
                    image,
                    str(next_platform.get("os") or "").strip(),
                    str(next_platform.get("arch") or "").strip(),
                )
                prepared_archive = prepared.get(key)
                if prepared_archive:
                    next_platform["archive"] = prepared_archive
                next_platforms.append(next_platform)
            next_item["platforms"] = next_platforms
        result.append(next_item)
    return result


def runtime_image_aliases(defaults: dict) -> list:
    aliases = defaults.get("runtime_image_aliases") or []
    return aliases if isinstance(aliases, list) else []


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("defaults_path")
    parser.add_argument("--preserve-api-key", action="store_true")
    args = parser.parse_args()

    defaults_path = Path(args.defaults_path)
    defaults = load_json(defaults_path)
    prepared_payload = load_optional_json(defaults_path.parent / "local-installer-artifacts.json")
    install_root = Path(defaults["install_root"])
    state_root = Path(defaults["state_root"])
    adapter_config_file = state_root / "adapter" / "runtime.json"
    jackett_config_dir = state_root / "jackett" / "config"
    jackett_data_dir = state_root / "jackett" / "data"
    jackett_config_file = jackett_config_dir / "Jackett" / "ServerConfig.json"
    adapter_jackett_config_dir = "/jackett-config"
    adapter_jackett_config_file = f"{adapter_jackett_config_dir}/Jackett/ServerConfig.json"
    compose_output_path = install_root / "generated" / "docker-compose.yml"
    api_key, existing_jackett_config = resolve_jackett_api_key(jackett_config_file)

    public_base_path = normalize_base_path(defaults.get("public_base_path"))
    write_json(
        jackett_config_file,
        jackett_server_config(existing_jackett_config, api_key, int(defaults["jackett_admin_port"]), public_base_path),
    )

    adapter_runtime = {
        "service_name": "jackett-runtime",
        "socket_path": "/run/nas/jackett/runtime.sock",
        "registry_socket_path": "/run/nas/service-registry.sock",
        "jackett_base_url": join_url_path("http://jackett:9117", public_base_path),
        "jackett_config_file": adapter_jackett_config_file,
        "torrent_download_base_url": join_url_path(f"http://{defaults['edge_proxy_service_key']}", public_base_path),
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
        "require_local_runtime_images": bool(defaults.get("require_local_runtime_images", False)),
        "runtime_image_archives": runtime_image_archives(defaults, prepared_payload),
        "runtime_image_aliases": runtime_image_aliases(defaults),
        "adapter_config_file": str(adapter_config_file),
        "jackett_config_dir": str(jackett_config_dir),
        "adapter_jackett_config_dir": adapter_jackett_config_dir,
        "jackett_data_dir": str(jackett_data_dir),
        "nas_run_dir": "/run/nas",
        "jackett_admin_port": defaults["jackett_admin_port"],
        "public_base_path": public_base_path,
        "timezone": host_timezone(),
        "host_timezone_files": existing_host_timezone_files(),
    }
    write_json(state_root / "layout.json", layout)
    print(str(state_root / "layout.json"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
