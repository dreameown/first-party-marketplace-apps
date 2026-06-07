# NexusGen MCP Adapter Contract

NexusGen MCP Adapter exposes the existing capability runtime-access surface as a
standard MCP Streamable HTTP endpoint. It is a protocol adapter, not a separate
tool kernel.

## Endpoint

```http
POST /api/mcp/{runtimeInstallId}
```

Example:

```http
POST /api/mcp/agent.hermes-runtime
```

The request must be authenticated by the same NexusGen user token or trusted
gateway identity used by the normal capability APIs.

## Supported Methods

- `initialize`
- `ping`
- `tools/list`
- `tools/call`

The adapter uses JSON-RPC 2.0 and MCP protocol version `2025-03-26`.

## Tool Discovery

`tools/list` reads the existing runtime access view:

```http
GET /api/capabilities/-/runtime-access/{runtimeInstallId}
```

The returned MCP tools are filtered by:

- caller user identity
- installed runtime owner
- runtime `runtimeToolAccess` policy
- capability availability and tool permissions

## Tool Calls

`tools/call` invokes the existing runtime access path:

```http
POST /api/capabilities/-/runtime-access/{runtimeInstallId}/{capabilityId}/invoke
```

The invocation keeps the existing capability behavior:

- synchronous and sync-wait execution
- capability queue policy
- generated artifact delivery
- filegateway isolation
- tool audit logging
- Docker app capability dispatch

MCP tool execution errors are returned as MCP tool results with `isError: true`.
Malformed JSON-RPC requests use protocol-level JSON-RPC errors.

## Generated Artifacts

Generated files, images, documents, and HTML pages are returned in MCP
`structuredContent` using the existing NexusGen result shape:

```json
{
  "generatedArtifacts": {
    "items": []
  },
  "draftFile": {
    "previewUrl": "/api/generated-artifacts/.../preview",
    "downloadUrl": "/api/generated-artifacts/.../download",
    "saveUrl": "/api/generated-artifacts/.../save"
  }
}
```

Clients should use `structuredContent` for UI cards and use `content` only as a
human-readable summary.
