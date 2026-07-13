# Smart Home Runtime Design

## Goal

Add a first-party marketplace application that installs Home Assistant Core and
Node-RED on NAS Docker, and exposes a safe, MCP-compatible smart-home service
to NexusGen agents. The installation must be a versioned, checksummed package;
it must never clone a Git repository or install dependencies from Git or npm at
device-install time.

## Scope

The first release supports:

- Home Assistant initial onboarding, device binding, and automation management
  through the Home Assistant UI.
- Node-RED authoring through the Node-RED editor, with Home Assistant nodes
  preinstalled in the image.
- Agent discovery of Home Assistant entities and state.
- Agent calls to approved Home Assistant control and automation tools.
- Agent discovery and execution of Node-RED flows explicitly published by the
  user with the `AI Flow Trigger` node.

The first release does not let an agent install add-ons or palettes, edit Home
Assistant configuration, manage Home Assistant users or secrets, edit/deploy
Node-RED flows, or call unregistered Node-RED nodes.

## Delivery Model

The application is `io.nexusgen.smart-home` and follows the existing
`jackett-runtime` first-party app convention:

- The marketplace manifest contains installer URL, SHA-256, image artifacts,
  lifecycle scripts, capability declarations, and no application-specific
  installer logic.
- The installer tarball contains all lifecycle scripts, systemd unit, templates,
  architecture-specific gateway binaries, and fixed configuration templates.
- The tarball's image artifacts are prebuilt and published to the first-party
  registry for `linux/amd64` and `linux/arm64`; installer execution only pulls
  or loads those pinned artifacts after integrity verification.
- Home Assistant, Node-RED, HA MCP, and the gateway run as separate services in
  one Docker Compose project. Only Home Assistant and Node-RED receive local
  loopback web-port bindings. HA MCP and the gateway have no host TCP binding.
- Every runtime setting, generated credential, image reference, port, and path
  is stored in JSON configuration under the application's state root. Runtime
  programs do not use environment variables as configuration.

## Runtime Components

### Home Assistant Core

Home Assistant Core owns its own persistent configuration directory. On first
launch it presents its normal onboarding UI. The user creates the administrator,
adds integrations, binds devices, and manages automations there. No administrator
password, access token, or device configuration is shipped in the installer.

### Node-RED

Node-RED owns a separate persistent user directory. Its custom image includes
the pinned Home Assistant WebSocket node package and the first-party
`node-red-contrib-nexusgen-ai-trigger` package. Palette installation is disabled
at runtime so device installation cannot fetch arbitrary npm packages.

The user creates and deploys flows only through the Node-RED editor. The app
does not access the Node-RED Admin API for agent execution or workflow editing.

### HA MCP

HA MCP is a fixed, license-reviewed upstream image. It is an internal MCP
server and is not exposed to the host network. Its version and digest are
recorded in the installer package and marketplace artifacts. The gateway is the
only component allowed to connect to it.

### Smart Home MCP Gateway

The gateway is a Go service following the Jackett Unix HTTP adapter pattern. It
provides the only MCP endpoint registered with the capability registry and
listens on `/run/nas/smart-home/runtime.sock`.

It is an MCP policy gateway, not an alternative MCP protocol:

1. `initialize` negotiates the same MCP protocol version and capabilities as
   the selected HA MCP upstream.
2. `tools/list` requests the upstream tool catalog, filters it through the
   fixed allowlist and policy metadata, then appends the two NexusGen Node-RED
   tools.
3. `tools/call` forwards an approved HA tool unchanged to HA MCP and preserves
   the upstream MCP result. It rejects unknown, hidden, malformed, or
   unauthorized calls with standard MCP error responses.
4. Calls for the Node-RED extension are handled by the gateway and never reach
   HA MCP.

The gateway's Node-RED extension tools are:

- `nexusgen_nodered_list_workflows`: return published workflow ID, display name,
  description, input JSON Schema, and execution risk.
- `nexusgen_nodered_run_workflow`: accept `workflowId` and `input`, validate
  input against the published schema, require confirmation when the published
  risk requires it, and request execution from the matching trigger node.

These tool names are intentionally namespaced. Direct HA MCP clients retain
compatibility for HA tools by changing only the MCP server URL; Node-RED
extensions are available only through the gateway.

### AI Flow Trigger Node

`node-red-contrib-nexusgen-ai-trigger` is a first-party Node-RED node bundled
inside the Node-RED image. A user places it at the entry of a flow and configures
a stable workflow ID, display name, optional description, input JSON Schema,
and an execution-risk enum. Deploying the flow registers the node with the
gateway through the private Compose network.

The node exposes one private invocation endpoint in the Node-RED runtime. It
accepts only requests authenticated with an installer-generated secret stored in
the application's JSON state. For a valid invocation it creates a Node-RED
message containing the validated user input and workflow metadata, then sends it
from the trigger node's output. The Node-RED Admin API remains inaccessible to
the gateway.

Removing, disabling, or redeploying a trigger removes its registration. A
workflow is therefore agent-callable only while its explicit trigger node is
deployed.

## Capability and Permission Model

The marketplace manifest registers these initial capabilities:

| Capability | MCP tool | Side effect | Confirmation |
| --- | --- | --- | --- |
| Smart-home discovery | approved HA discovery/state tools | read | never |
| Smart-home control | approved HA service/control tools | write | policy by entity risk |
| Automation trigger | approved HA automation tool | write | policy by automation risk |
| List workflows | `nexusgen_nodered_list_workflows` | read | never |
| Run workflow | `nexusgen_nodered_run_workflow` | write | workflow risk enum |

The allowlist is a typed gateway configuration, not tool-name pattern matching.
Risk is represented by integer enums shared by gateway configuration, trigger
registration, and capability metadata. A default deny policy applies to all
upstream tools absent from the allowlist.

The first release treats lock, alarm, garage-door, and security-domain service
calls as confirmation-required even if the upstream tool itself has no such
flag. Workflow risk is explicitly selected by the user in the trigger node and
is enforced by the gateway.

## Lifecycle

1. The application store downloads and verifies the installer tarball and image
   artifacts.
2. The installer creates the application layout, private Docker network, JSON
   state, random internal credential, Compose file, and systemd service.
3. The runtime starts Home Assistant, Node-RED, HA MCP, and the gateway.
4. The app entry opens Home Assistant onboarding. The user performs all account,
   device, integration, automation, and Node-RED flow setup.
5. When the user publishes an `AI Flow Trigger`, it becomes discoverable to the
   gateway. HA capabilities become available only once HA MCP reports ready.
6. Stop, update, and uninstall follow the existing packaged-app lifecycle. An
   update preserves Home Assistant and Node-RED persistent data. Uninstall asks
   for explicit data-retention choice rather than silently deleting user data.

## Failure Handling

- The gateway reports unavailable rather than returning fabricated state when HA
  MCP, Home Assistant, or Node-RED is unhealthy.
- An unavailable trigger registration causes the corresponding workflow to be
  omitted from discovery and rejected on execution.
- Schema validation, authentication failures, policy rejections, and upstream
  errors are emitted as structured MCP errors with stable numeric codes.
- Gateway health is based on Unix socket availability plus individual dependency
  probes; no hidden fallback to a direct container endpoint is permitted.
- Gateway calls have bounded timeouts and request IDs for audit correlation.

## Test Strategy

- Unit tests cover policy allow/deny decisions, MCP request and response
  preservation, numeric error codes, schema validation, confirmation selection,
  workflow registry lifecycle, and HA/Node-RED health translation.
- Node-RED node tests cover registration, deregistration, authenticated trigger
  delivery, invalid input rejection, and message construction.
- Package tests render Compose and validate that all services use pinned images,
  persistent volumes, private networking, no Git/npm runtime installation, and
  no published HA MCP/gateway ports.
- Integration tests run the gateway against stub HA MCP and Node-RED trigger
  services to prove a compatible HA tool pass-through and a published workflow
  invocation.
- Build verification produces both architecture binaries and an installer
  package, then validates its manifest and checksum.

## Non-Goals

- Home Assistant OS or Supervisor Add-ons.
- HACS support.
- Dynamic palette or MCP plugin installation.
- Direct agent access to Docker, Home Assistant configuration files, Node-RED
  flow definitions, Admin APIs, credentials, or secrets.
- Automatic publishing of every Node-RED flow.
