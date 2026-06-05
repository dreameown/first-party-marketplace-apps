# Hermes Agent Runtime

Hermes Agent is installed as a standalone marketplace application. It is not a
single tool capability, it does not inject skills into NexusGen, and it should
not require Hermes-specific pages or routes in the NexusGen shell.

## Runtime endpoint

- Default host endpoint: `http://127.0.0.1:38643/v1`
- Default web endpoint: `http://127.0.0.1:38645`
- Default model id: `hermes-agent`
- Host data root: `${NAS_AI_WORKSPACE_ROOT_HOST}/agent/hermes-runtime` or
  `${NAS_WEED_MOUNT_HOST}/${NAS_AI_WORKSPACE_REL}/agent/hermes-runtime`
- App-scoped skill source: Hermes official optional skills (`official`)
- Container workspace: `/workspace`

## Isolation

Hermes does not receive the host Docker socket, the NAS data disk, or `/run/nas`. It only mounts its own data root and workspace.

One sidecar proxy bridges the NAS AI gateway Unix socket to a compose-internal HTTP endpoint:

- AI gateway: `http://nas-ai-gateway-proxy:8644/v1`

The proxy sidecar mounts `/run/nas` read-only. Raw file-gateway access is not exposed directly to Hermes because `file-gateway` is user scoped through request headers. User data access should be mediated by NexusGen with a per-run scoped token or by copying explicitly selected attachments into `/workspace`.

Hermes output artifacts stay in `/workspace` until the user explicitly saves or exports them into their NAS files.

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
