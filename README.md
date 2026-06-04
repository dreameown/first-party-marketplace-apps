# First-Party Marketplace Apps

This project owns first-party NAS marketplace app packages.

Marketplace app packages are installable runtime products. They may extend NAS
agent capabilities through explicit manifests, but they must not rely on hidden
skill injection or broad host mounts.

## Layout

- `apps/hermes-agent-runtime`: Hermes agent runtime engine package.
- `docs/CAPABILITY_APP_DEVELOPMENT.md`: capability manifest, endpoint, API, queue, and exposure protocol for app developers.

## Capability Model

First-party apps use explicit capability declarations:

- `agentCapabilities`: app tools exposed through NexusGen's capability registry.
- `agentCapabilityExtensions`: which agent engines can use those capabilities.
- `agentRuntime`: runtime engine metadata for full agent runtimes such as Hermes.

For app development requirements and the public capability API contract, read
[`docs/CAPABILITY_APP_DEVELOPMENT.md`](docs/CAPABILITY_APP_DEVELOPMENT.md).

Hermes-specific rules:

- Hermes is a runtime engine product, not a tool bundle.
- Hermes may read user data only through a NexusGen-mediated scoped data broker
  or through attachments copied into its workspace for a specific run.
- Hermes must not receive the host Docker socket, broad host filesystem mounts,
  or raw NAS service sockets.
- Hermes artifacts are staged in its workspace and should become user files only
  after an explicit save/export action.

## Build

```bash
./scripts/build-app.sh hermes-agent-runtime
```

Artifacts are written under each app's `dist/` directory.
