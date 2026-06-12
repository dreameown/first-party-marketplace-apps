# Hermes Local Development Profile

This profile lets Hermes develop against the marketplace local App Broker without
installing the main system.

## Start Broker

From `first-party-marketplace-apps`:

```bash
./scripts/run-app-dev-profile.sh hermes-agent-runtime
```

The profile listens on:

```text
http://127.0.0.1:39080
```

Use:

```http
Authorization: Bearer dev-only-token
```

## Runtime Endpoints

Point Hermes MCP/runtime access development to:

```text
MCP endpoint:    http://127.0.0.1:39080/api/mcp/agent.hermes-runtime
Runtime access:  http://127.0.0.1:39080/api/capabilities/-/runtime-access/agent.hermes-runtime
```

Model inference is separate. For single-module development, point Hermes'
OpenAI-compatible model settings to a local or remote development model endpoint:

```text
OPENAI_BASE_URL=http://127.0.0.1:8000/v1
HERMES_MODEL_ID=dev-chat-model
```

Do not use the model endpoint to bypass file access, artifact draft creation, or
capability governance.

## Included Fixtures

The profile includes:

- `vendor.hermesDev.lookup` in domain `library`
- `vendor.hermesDev.renderDraft` in domain `document`
- `vendor.hermesDev.imageGenerate` in domain `generation` with intent `image.generate`

These names are development-only and must not be copied into production manifests.
