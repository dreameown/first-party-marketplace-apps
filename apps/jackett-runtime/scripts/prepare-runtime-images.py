#!/usr/bin/env python3
import json
import subprocess
import sys
from pathlib import Path


def load_json(path: Path) -> dict:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def normalize_arch(arch: str) -> str:
    value = arch.strip().lower()
    aliases = {
        "x86_64": "amd64",
        "aarch64": "arm64",
    }
    return aliases.get(value, value)


def docker_platform() -> tuple[str, str]:
    result = subprocess.run(
        ["docker", "info", "--format", "{{.OSType}}/{{.Architecture}}"],
        check=True,
        text=True,
        stdout=subprocess.PIPE,
    )
    raw = result.stdout.strip()
    if "/" not in raw:
        raise ValueError(f"unexpected docker platform: {raw}")
    os_name, arch = raw.split("/", 1)
    return os_name.strip().lower(), normalize_arch(arch)


def inspect_image_platform(image: str) -> tuple[str, str] | None:
    result = subprocess.run(
        ["docker", "image", "inspect", image],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    if result.returncode != 0:
        return None
    payload = json.loads(result.stdout)
    if not payload:
        return None
    item = payload[0]
    os_name = str(item.get("Os") or "").strip().lower()
    arch = normalize_arch(str(item.get("Architecture") or ""))
    if not os_name or not arch:
        return None
    return os_name, arch


def image_exists_for_platform(image: str, platform: tuple[str, str]) -> bool:
    inspected = inspect_image_platform(image)
    if inspected is None:
        return False
    return inspected == platform


def docker_tag(source: str, target: str) -> None:
    subprocess.run(["docker", "tag", source, target], check=True)


def apply_image_aliases(layout: dict, platform: tuple[str, str]) -> None:
    aliases = layout.get("runtime_image_aliases") or []
    if not isinstance(aliases, list):
        raise ValueError("runtime image aliases must be an array")
    for item in aliases:
        if not isinstance(item, dict):
            raise ValueError("runtime image alias entry must be an object")
        target = str(item.get("target") or "").strip()
        sources = item.get("sources") or []
        if not target:
            raise ValueError("runtime image alias target is required")
        if image_exists_for_platform(target, platform):
            continue
        if not isinstance(sources, list):
            raise ValueError("runtime image alias sources must be an array")
        for raw_source in sources:
            source = str(raw_source or "").strip()
            if not source:
                continue
            if image_exists_for_platform(source, platform):
                print(f"[jackett-runtime] tag local runtime image {source} as {target}", flush=True)
                docker_tag(source, target)
                break


def docker_load(archive_path: Path) -> None:
    subprocess.run(["docker", "load", "-i", str(archive_path)], check=True)


def archive_path(root: Path, raw_path: object) -> Path:
    path = Path(str(raw_path or "").strip())
    if not path:
        raise ValueError("runtime image archive path is required")
    if path.is_absolute():
        return path
    return root / path


def archive_for_platform(item: dict, platform: tuple[str, str]) -> Path | None:
    platforms = item.get("platforms") or []
    if not isinstance(platforms, list):
        raise ValueError("runtime image archive platforms must be an array")
    target_os, target_arch = platform
    for candidate in platforms:
        if not isinstance(candidate, dict):
            raise ValueError("runtime image archive platform entry must be an object")
        os_name = str(candidate.get("os") or "").strip().lower()
        arch = normalize_arch(str(candidate.get("arch") or ""))
        if (os_name, arch) == (target_os, target_arch):
            return Path(str(candidate.get("archive") or "").strip())
    return None


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: prepare-runtime-images.py <app-root> <layout.json>", file=sys.stderr)
        return 2

    root = Path(sys.argv[1]).resolve()
    layout = load_json(Path(sys.argv[2]))
    archives = layout.get("runtime_image_archives") or []
    require_local = bool(layout.get("require_local_runtime_images"))
    platform = docker_platform()

    apply_image_aliases(layout, platform)

    missing: list[str] = []
    for item in archives:
        if not isinstance(item, dict):
            raise ValueError("runtime image archive entry must be an object")
        image = str(item.get("image") or "").strip()
        if not image:
            raise ValueError("runtime image archive image is required")
        if image_exists_for_platform(image, platform):
            continue
        selected_archive = archive_for_platform(item, platform)
        if selected_archive is None:
            missing.append(f"{image} ({platform[0]}/{platform[1]} archive not declared)")
            continue
        archive = archive_path(root, selected_archive)
        if archive.is_file():
            print(
                f"[jackett-runtime] load runtime image {image} for {platform[0]}/{platform[1]} from {archive}",
                flush=True,
            )
            docker_load(archive)
        if not image_exists_for_platform(image, platform):
            inspected = inspect_image_platform(image)
            if inspected is not None:
                found = f"{inspected[0]}/{inspected[1]}"
                missing.append(f"{image} ({archive}; loaded platform {found}, expected {platform[0]}/{platform[1]})")
            else:
                missing.append(f"{image} ({archive})")

    if missing and require_local:
        print("[jackett-runtime][error] required runtime image is not available locally:", file=sys.stderr)
        for item in missing:
            print(f"  - {item}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
