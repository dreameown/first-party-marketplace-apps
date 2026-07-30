#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["package_version"])' "$ROOT/config/install.defaults.json")"
REGISTRY=""
PLATFORMS="linux/amd64,linux/arm64"

usage() {
  cat <<USAGE
usage: $0 <registry> [--platforms <os/arch[,os/arch...]>]

Build and push the Smart Home runtime image as an explicit multi-platform
manifest list, then verify the pushed tag exposes every requested platform.

Arguments:
  registry                  Docker registry host, for example docker.nexusgen.one

Options:
  --platforms <platforms>   Comma-separated Docker platforms.
                            Default: linux/amd64,linux/arm64
USAGE
}

if [[ $# -lt 1 ]]; then
  usage >&2
  exit 2
fi

REGISTRY="$1"
shift
while [[ $# -gt 0 ]]; do
  case "$1" in
    --platforms)
      PLATFORMS="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[smart-home-build-images][error] unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$REGISTRY" || "$REGISTRY" == */* ]]; then
  echo "[smart-home-build-images][error] registry must be a registry host, not an image path" >&2
  exit 2
fi

python3 - "$PLATFORMS" <<'PY'
import sys

platforms = [item.strip() for item in sys.argv[1].split(",") if item.strip()]
if not platforms:
    raise SystemExit("platforms must not be empty")
seen = set()
for platform in platforms:
    parts = platform.split("/")
    if len(parts) != 2 or not all(parts):
        raise SystemExit(f"platform must use os/arch format: {platform}")
    if platform in seen:
        raise SystemExit(f"duplicate platform: {platform}")
    seen.add(platform)
PY

IMAGE="$REGISTRY/library/nas-smart-home-runtime:$VERSION"
mkdir -p "$ROOT/dist"

echo "[smart-home-build-images] buildx push $IMAGE platforms=$PLATFORMS"
docker buildx build \
  --platform "$PLATFORMS" \
  -f "$ROOT/docker/Dockerfile.runtime" \
  -t "$IMAGE" \
  --push \
  "$ROOT"

echo "[smart-home-build-images] verify pushed manifest $IMAGE"
docker buildx imagetools inspect "$IMAGE" > "$ROOT/dist/runtime-image.imagetools.txt"
python3 - "$ROOT/dist/runtime-image.imagetools.txt" "$PLATFORMS" <<'PY'
import re
import sys
from pathlib import Path

inspect_text = Path(sys.argv[1]).read_text(encoding="utf-8")
required = [item.strip() for item in sys.argv[2].split(",") if item.strip()]
available = set(re.findall(r"Platform:\s*([^\s]+)", inspect_text))
missing = [platform for platform in required if platform not in available]
if missing:
    raise SystemExit(f"pushed manifest missing platform(s): {', '.join(missing)}")
if "Digest:" not in inspect_text:
    raise SystemExit("pushed manifest digest was not reported")
PY

echo "$IMAGE"
