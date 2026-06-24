# First-Party Marketplace Apps

This project owns first-party NAS marketplace app packages.

Marketplace app packages are installable runtime products. They may extend NAS
agent capabilities through explicit manifests, but they must not rely on hidden
skill injection or broad host mounts.

Runtime core state must live under `${NAS_STATE_DIR}/apps/<app-id>` by default,
and long-running container workspaces must default to `${NAS_DOCKER_WORKSPACE_ROOT}`.
The NAS data disk is for user files and model/large asset storage, not SQLite/WAL
databases, locks, sessions, plugins, lifecycle state, or long-lived bind-mounted
task workspaces. See
[APP_ENVIRONMENT_CONTRACT.md#路径管理契约](docs/APP_ENVIRONMENT_CONTRACT.md#路径管理契约).

## Layout

| Directory | Purpose |
|-----------|---------|
| `apps/ai-file-operations/` | Built-in AI file operation capability declaration |
| `apps/ai-web-operations/` | Built-in AI web search and page operation capability declaration |
| `apps/hermes-agent-runtime/` | Hermes agent runtime engine package |
| `apps/sensenova-u1-runtime/` | SenseNova-U1 local image generation runtime package |
| `apps/jackett-runtime/` | Jackett BT search capability package |
| `apps/whisperx-subtitle-runtime/` | WhisperX precise subtitle extraction capability package |
| `docs/` | Complete documentation for app developers |
| `scripts/` | Build scripts |

## Documentation

### Core Documents

| Document | Description |
|----------|-------------|
| [CAPABILITY_APP_DEVELOPMENT.md](docs/CAPABILITY_APP_DEVELOPMENT.md) | **Main guide** for capability manifest, endpoint, API, queue, and exposure protocol |
| [CAPABILITY_SYSTEM_ARCHITECTURE.md](docs/CAPABILITY_SYSTEM_ARCHITECTURE.md) | Capability core, tool provider, agent catalog, runtime access, and marketplace boundaries |
| [APP_ENVIRONMENT_CONTRACT.md](docs/APP_ENVIRONMENT_CONTRACT.md) | Local simulator, device staging, release production, and app path management contract |
| [SUPPORTED_CAPABILITY_CONTRACT.md](docs/SUPPORTED_CAPABILITY_CONTRACT.md) | Supported domains, intents, tool-name reservation, manifest requirements, and compatibility checklist |

### Operational Documents

| Document | Description |
|----------|-------------|
| [APP_CAPABILITY_TESTING.md](docs/APP_CAPABILITY_TESTING.md) | Testing procedures including widget save/load to target machine directory |
| [HERMES_LOCAL_DEV_AND_SKILLS_WORKFLOW.md](docs/HERMES_LOCAL_DEV_AND_SKILLS_WORKFLOW.md) | Human-readable Hermes local simulator, skills install/test/develop, and packaging workflow |
| [APP_PACKAGING_GUIDE.md](docs/APP_PACKAGING_GUIDE.md) | Build modes (tar.gz, Docker, hybrid), packaging flow, and Center App Store integration |
| [APP_OPERATION_SPEC.md](docs/APP_OPERATION_SPEC.md) | Operations standard including capability loading, runtime management, and monitoring |

## Quick Start

```bash
# Build an app
./scripts/build-app.sh hermes-agent-runtime
./scripts/build-app.sh jackett-runtime
./scripts/build-app.sh sensenova-u1-runtime

# Artifacts are written to apps/*/dist/
```

## App Types

### Hermes Agent Runtime

Hermes is a **runtime engine product**, not a tool bundle:

- Routes complete agent runs, not wrapped as a tool
- Container limited to its own workspace
- Reaches NAS file/AI services only through internal HTTP proxies
- Must not receive host Docker socket, broad host filesystem mounts, or raw NAS service sockets
- Artifacts staged in workspace, saved only after explicit user action

### Jackett Runtime

Jackett is a **standalone download capability package** (`net.jackett`):

- BT search exposed only through `jackett-search` / `torrent.search`
- NexusGen download gateway delegates search to Capability Core
- Transmission and aria2 remain in `download-gateway`
- Runtime config, compose layout, and adapter settings are JSON files only
- App delivery is declared through `artifacts`: installer package, registry image, and per-platform Docker image archives

### AI File Operations

AI File Operations is a **builtin capability declaration** (`ai.file-operations`):

- No Docker runtime, installer package, or private workspace
- Publishes built-in NexusGen file tools through App Store governance
- Actual execution remains in-process and uses the current user, ACL checks, and file-gateway
- Third-party apps must not use `builtin_capability` or reuse built-in tool names

### AI Web Operations

AI Web Operations is a **builtin capability declaration** (`ai.web-operations`):

- No Docker runtime, browser daemon, installer package, or hidden search endpoint
- Publishes built-in web tools through App Store governance
- `webSearch` requires an explicitly configured search provider
- User-supplied page URLs are restricted to public HTTP/HTTPS addresses

### SenseNova-U1 Runtime

SenseNova-U1 is a **local image generation capability package**:

- Runtime images, model requirements, skills, installer scripts, and app-store manifest must live with the app package
- Runtime image tar files and model archives are delivery artifacts, not hardcoded Docker registry assumptions
- Center App Store consumes app manifest through generic store-app seed script
- Must not keep one-off SenseNova seed scripts

### WhisperX Subtitle Runtime

WhisperX Subtitle Runtime is a **local subtitle extraction capability package**:

- Accepts authorized HTTP/HTTPS source video URLs instead of broad host file mounts
- Runs ffmpeg audio extraction, faster-whisper transcription, WhisperX alignment, and subtitle resegmentation inside app-owned workspace/state volumes
- Emits SRT, VTT, and JSON artifacts for later import through controlled file-gateway write paths
- Keeps model cache, workspace, and task SQLite under app-owned Docker volumes, not the NAS user data disk

## Artifact Delivery Model

First-party apps declare installable payloads through `artifacts` in `manifests/app-store.json`.

- `installer_package`: signed app tar/tar.zst downloaded from Center/CDN
- `docker_image_registry`: registry image reference for online installs
- `docker_image_archive`: per-platform Docker image tar for offline or China-mainland installs
- `binary_archive` / `model_archive` / `compose_bundle`: non-Docker payloads used by richer runtimes

`dockerImage` remains a compatibility/display field only. New installers should select artifacts by type and platform instead of assuming Docker Hub availability.

## Capability Model

First-party apps use explicit capability declarations:

- `agentCapabilities`: App tools exposed through NexusGen's capability registry
- `agentCapabilityExtensions`: Producer-side capability metadata (exposed domains, capability ids)
- `runtimeToolAccess`: Consumer-side runtime policy (allowed domains, denied tools, risk limits)
- `agentRuntime`: Runtime engine metadata for full agent runtimes

## Widget (控件) Save/Load

Widgets can be saved to the target machine directory and automatically loaded:

```bash
# Save widget to target directory
sudo mkdir -p /opt/nas-stack/apps/{app-id}/widgets
sudo tee /opt/nas-stack/apps/{app-id}/widgets/my-widget.json > /dev/null << 'EOF'
{
  "id": "my-widget-001",
  "name": "我的控件",
  "type": "capability-card",
  "capabilityId": "jackett-search"
}
EOF

# Refresh widgets
curl -X POST -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/{app-id}/widgets/refresh"
```

See [APP_CAPABILITY_TESTING.md](docs/APP_CAPABILITY_TESTING.md#六控件widget-保存与加载规范) and [APP_OPERATION_SPEC.md](docs/APP_OPERATION_SPEC.md#四控件保存与加载规范) for detailed specifications.

## Packaging Modes

| Mode | Use Case | Format |
|------|----------|--------|
| tar.gz | Script/config apps | Single archive with SHA256 |
| Docker | Runtime environments | Docker image + compose |
| Hybrid | Docker + extra config | Docker + config archive |

See [APP_PACKAGING_GUIDE.md](docs/APP_PACKAGING_GUIDE.md#二打包模式) for details.

## Build Commands

```bash
# Build all first-party apps
for app in hermes-agent-runtime jackett-runtime sensenova-u1-runtime whisperx-subtitle-runtime; do
  ./scripts/build-app.sh "$app"
done

# Check built packages
ls -la apps/*/dist/
```
