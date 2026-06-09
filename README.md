# First-Party Marketplace Apps

This project owns first-party NAS marketplace app packages.

Marketplace app packages are installable runtime products. They may extend NAS
agent capabilities through explicit manifests, but they must not rely on hidden
skill injection or broad host mounts.

## Layout

- `apps/hermes-agent-runtime`: Hermes agent runtime engine package.
- `apps/sensenova-u1-runtime`: SenseNova-U1 local image generation runtime package.
- `apps/jackett-runtime`: Jackett BT search capability package.
- `docs/CAPABILITY_APP_DEVELOPMENT.md`: capability manifest, endpoint, API, queue, and exposure protocol for app developers.
- `docs/CAPABILITY_SYSTEM_ARCHITECTURE.md`: capability core, tool provider, agent catalog, runtime access, and marketplace boundaries.
- `docs/APP_ENVIRONMENT_CONTRACT.md`: local simulator, device staging, and release production environment contract.

## Capability Model

First-party apps use explicit capability declarations:

- `agentCapabilities`: app tools exposed through NexusGen's capability registry.
- `agentCapabilityExtensions`: producer-side capability metadata such as exposed
  domains and capability ids. It must not hard-bind a producer app to a concrete
  runtime engine.
- `runtimeToolAccess`: consumer-side runtime policy. Runtime engines such as
  Hermes declare allowed domains, denied tools, denied permissions, and risk
  limits; NexusGen dynamically matches this policy against the current capability
  registry.
- `agentRuntime`: runtime engine metadata for full agent runtimes such as Hermes.

For app development requirements and the public capability API contract, read
[`docs/CAPABILITY_APP_DEVELOPMENT.md`](docs/CAPABILITY_APP_DEVELOPMENT.md).
For the capability system boundary, read
[`docs/CAPABILITY_SYSTEM_ARCHITECTURE.md`](docs/CAPABILITY_SYSTEM_ARCHITECTURE.md).
For local simulation and release environment rules, read
[`docs/APP_ENVIRONMENT_CONTRACT.md`](docs/APP_ENVIRONMENT_CONTRACT.md).

Hermes-specific rules:

- Hermes is a runtime engine product, not a tool bundle.
- Hermes may read user data only through a NexusGen-mediated scoped data broker
  or through attachments copied into its workspace for a specific run.
- Hermes must not receive the host Docker socket, broad host filesystem mounts,
  or raw NAS service sockets.
- Hermes artifacts are staged in its workspace and should become user files only
  after an explicit save/export action.

Jackett-specific rules:

- Jackett is a standalone download search capability package (`net.jackett`).
- BT search is exposed only through `jackett-search` / `torrent.search`; NexusGen download gateway delegates search to Capability Core.
- qBittorrent and aria2 remain in `download-gateway`; Jackett is not bundled there.
- Runtime config, compose layout, and adapter settings are JSON files only.

SenseNova-specific rules:

- SenseNova-U1 is a local image generation capability package, not a core data
  service module.
- Runtime images, model requirements, skills, installer scripts, and app-store
  manifest must live with the app package under `apps/sensenova-u1-runtime`.
- Center App Store consumes the app manifest through the generic store-app seed
  script; it must not keep one-off SenseNova seed scripts.

## Build

```bash
./scripts/build-app.sh hermes-agent-runtime
./scripts/build-app.sh sensenova-u1-runtime
./scripts/build-app.sh jackett-runtime
```

Artifacts are written under each app's `dist/` directory.
