# Hermes Agent Runtime

Hermes Agent is installed as a standalone marketplace application. It is not a
single tool capability, it does not inject skills into NexusGen, and it should
not require Hermes-specific pages or routes in the NexusGen shell.

## Runtime endpoint

- Default host endpoint: `http://127.0.0.1:38643/v1`
- Default web endpoint: `http://127.0.0.1:38645`
- Default model id: `hermes-agent`
- Host data root: `${NAS_STATE_DIR}/apps/hermes-agent-runtime/data`
- Host workspace root: `${NAS_AI_WORKSPACE_ROOT_HOST}/agent/hermes-runtime/workspace` or
  `${NAS_WEED_MOUNT_HOST}/${NAS_AI_WORKSPACE_REL}/agent/hermes-runtime/workspace`
- App-scoped skill source: Hermes official optional skills (`official`)
- Container workspace: `/workspace`

## Isolation

Hermes does not receive the host Docker socket, the NAS data disk, or `/run/nas`. It only mounts its own data root and workspace.

One sidecar proxy bridges the NAS AI gateway Unix socket to a compose-internal HTTP endpoint:

- AI gateway: `http://nas-ai-gateway-proxy:8644/v1`

The proxy sidecar mounts `/run/nas` read-only. Raw file-gateway access is not exposed directly to Hermes because `file-gateway` is user scoped through request headers. User data access should be mediated by NexusGen with a per-run scoped token or by copying explicitly selected attachments into `/workspace`.

Hermes and its plugins may create deliverables inside `/workspace`. NexusGen imports completed runtime artifacts as drafts so the user receives preview, download, and save actions without giving Hermes direct write access to user-managed files.

The browser/API path runs Hermes through ACP. For each browser turn,
`hermes-api-adapter` resumes or creates an owner-scoped ACP session and registers
a short-lived NexusGen MCP server for that turn. The local MCP endpoint proxies
to `/api/mcp/agent.hermes-runtime` through the NAS backend, so the backend still
evaluates the logged-in user and the app's `runtimeToolAccess` policy before any
provider runs. Tool results are captured back into the adapter response so
generated files and images can render as NexusGen draft artifacts.

Hermes ACP turns are treated as heavyweight LLM work. The adapter admits one
global Hermes turn at a time on the default runtime, while keeping per-user
session and memory isolation. When a browser stop request interrupts a turn, the
adapter cancels the local ACP process and enters a short drain window before it
accepts another run. This protects small local LLM services where killing the
client process does not guarantee that the upstream model request has already
released its own execution slot.

Hermes does not install NexusGen-specific local tool plugins. NexusGen
capabilities are exposed to Hermes only through the per-turn MCP server, keeping
tool discovery, authorization, audit, and execution in one NexusGen capability
kernel.

## Skills

Hermes skills are app-scoped. The manifest declares `skills` and `component.skills`
for the Hermes official optional skill library, and the bundled skill metadata is
mounted read-only at `/opt/nas/hermes-app-skills` for the Hermes runtime. These
skills must not be added to the base NexusGen system skill list.

## Runtime tool access

`manifests/app-store.json` declares `runtimeToolAccess` with numeric policy
states. The default is deny; only listed domains or tool names are exposed by
the NexusGen mediated tool proxy. The policy is evaluated against the current
capability registry at runtime, so Hermes does not need to be reinstalled when a
new producer app such as an image generator is installed later.

Hermes' browser path uses ACP sessions with the `hermes-acp` toolset plus the
per-turn NexusGen MCP server. The default config keeps a reduced local toolset
list rather than the broad `hermes-cli` toolset:

- `safe`
- `skills`
- `todo`
- `clarify`

Generated files and images in ACP should call the MCP-registered
`mcp_nexusgen_*` tools, which delegate to the local NexusGen capabilities.

Producer apps must not name Hermes directly. They declare `domain`, `catalog`,
permissions, and endpoint metadata; Hermes declares which domains and risk
levels it accepts. File access remains file-gateway mediated, and generated
artifacts remain drafts until the user saves or exports them.

## Install

```bash
sudo /opt/nas-stack/app-installers/hermes-agent-runtime/scripts/install-app.sh
```

The installer is idempotent. If the same package version is already installed, it keeps the current app root and only ensures the systemd service is present.

Runtime image download is app-scoped. The installer first checks for the
canonical `nousresearch/hermes-agent:latest` image. If it is absent, it pulls
from the package-declared candidate list in `images/hermes-agent-runtime-images.list`
and tags the successful candidate back to the canonical image name. It does not
change the customer's Docker daemon mirror configuration.

## Runtime Storage

Hermes keeps adapter session homes, Git/Python/Node/Cargo client config, and
ACP state under `/opt/data` inside the container. By default this is bound from:

```text
${NAS_STATE_DIR}/apps/hermes-agent-runtime/data
```

Generated files and task workspace remain under `/workspace`, bound from the NAS
AI workspace on the data disk:

```text
${NAS_AI_WORKSPACE_ROOT_HOST}/agent/hermes-runtime/workspace
```

Keeping `/opt/data` on the system state partition keeps Hermes' SQLite session
store, gateway lock, and ACP homes independent from SeaweedFS/FUSE availability.
The system app installer state under
`/var/lib/nas/app-installers/hermes-agent-runtime` is still used for small
installer files such as the API key and runtime env file, while user-visible
generated artifacts remain in the workspace on the data disk.

## Overseas Network Access

Hermes runs inside isolated containers, so overseas network policy must be
declared before the runtime starts. The installer reads `/etc/nas/nas.env` and
supports these app-scoped settings:

- `NAS_HERMES_NETWORK_ACCESS_MODE=0`: direct access only.
- `NAS_HERMES_NETWORK_ACCESS_MODE=1`: use `NAS_HERMES_OUTBOUND_PROXY_URL` for
  HTTP, HTTPS, and generic proxy-aware clients.
- `NAS_HERMES_NETWORK_ACCESS_MODE=2`: use
  `NAS_HERMES_GITHUB_MIRROR_BASE_URL` as a GitHub Git mirror through a generated
  `/opt/data/gitconfig`.
- `NAS_HERMES_NETWORK_ACCESS_MODE=3`: enable both proxy and GitHub mirror.

GitHub mirror source selection:

- `NAS_HERMES_GITHUB_MIRROR_PROFILE=0`: require
  `NAS_HERMES_GITHUB_MIRROR_BASE_URL` when GitHub mirror mode is enabled.
- `NAS_HERMES_GITHUB_MIRROR_PROFILE=1`: use the bundled public GitHub proxy
  preset `https://gh-proxy.com/https://github.com/`.

The public preset is convenient but third-party operated. For production or
private repositories, prefer your own HTTPS proxy and set
`NAS_HERMES_GITHUB_MIRROR_BASE_URL` explicitly.

GitHub tree skill installs are handled by the Hermes runtime job queue through
the `nas_enqueue_runtime_job` tool. The main Hermes run only enqueues and polls
the job; the background worker clones the requested repository tree, scans for
directories containing `SKILL.md`, and enforces bounded installs: 256 MiB target
content and 4096 files. Installed skills are written under the persistent
Hermes data home, not the application install directory, so normal app updates
do not remove user-installed skills.

`NAS_HERMES_NO_PROXY` can add extra comma-separated direct hosts. The runtime
always appends NAS internal hosts such as `nas-host-gateway`,
`nas-ai-gateway-proxy`, `hermes-agent-runtime`, and localhost so internal API
traffic stays on the local network.

Package manager mirrors are controlled separately:

- `NAS_HERMES_MIRROR_PROFILE=0`: package managers use their upstream defaults.
- `NAS_HERMES_MIRROR_PROFILE=1`: enable the mainland public mirror profile for
  pip and uv (`pypi.tuna.tsinghua.edu.cn`), npm (`registry.npmmirror.com`), Go
  (`goproxy.cn`), Cargo (`rsproxy.cn`), and Hugging Face
  (`hf-mirror.com`).

Each mirror can be overridden with an app-scoped value:
`NAS_HERMES_PIP_INDEX_URL`, `NAS_HERMES_UV_INDEX_URL`,
`NAS_HERMES_NPM_REGISTRY_URL`, `NAS_HERMES_GO_PROXY_URL`,
`NAS_HERMES_GO_SUMDB`, `NAS_HERMES_CARGO_REGISTRY_URL`,
`NAS_HERMES_CARGO_GIT_INDEX_URL`, and `NAS_HERMES_HF_ENDPOINT_URL`.

Example for a China mainland deployment with a local proxy and a GitHub mirror:

```bash
NAS_HERMES_NETWORK_ACCESS_MODE=3
NAS_HERMES_GITHUB_MIRROR_PROFILE=1
NAS_HERMES_MIRROR_PROFILE=1
NAS_HERMES_OUTBOUND_PROXY_URL=http://nas-host-gateway:7890
```

After changing these values, restart the app with
`sudo /opt/nas-stack/apps/hermes-agent-runtime/scripts/start-runtime.sh`.

When started, the app writes an edge-proxy fragment to
`/var/lib/nas/edge-proxy.d/hermes-agent-runtime.json`:

- `agent.hermes-runtime -> 127.0.0.1:${HERMES_WEB_HOST_PORT}`
- `hermes-agent-runtime -> 127.0.0.1:${HERMES_WEB_HOST_PORT}`
- `hermes-agent -> 127.0.0.1:${HERMES_WEB_HOST_PORT}`

The fragment is removed when the runtime is stopped or uninstalled. Edge-proxy
reloads fragments periodically, so callers can route through edge-proxy by
setting `x-nas-service: agent.hermes-runtime`.

## Package

```bash
./scripts/build-package.sh
```

The archive is written under `dist/`.
