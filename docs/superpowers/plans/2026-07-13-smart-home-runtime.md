# Smart Home Runtime Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a first-party Docker marketplace app that safely proxies approved Home Assistant MCP tools and provides explicitly published Node-RED workflow tools.

**Architecture:** `apps/smart-home-runtime` follows the Jackett packaged-app layout. Its Go gateway is the sole Unix-socket MCP endpoint, proxies HA MCP exactly for allowed calls, and adds Node-RED tools. A bundled Node-RED node publishes only user-selected flows.

**Tech Stack:** Go 1.24, standard library HTTP/JSON, Node-RED custom node JavaScript, Docker Compose, JSON configuration, Python packaging helpers.

## Global Constraints

- No Git clone or npm install occurs during NAS install or runtime.
- Runtime settings and generated credentials are JSON; runtime programs do not read environment configuration.
- Gateway policy uses exact typed tool IDs and integer risk enums; hidden tools are default-deny.
- The gateway never calls the Node-RED Admin API.
- HA MCP and gateway do not publish host TCP ports.

---

## File Structure

- `apps/smart-home-runtime/internal/mcp/`: MCP JSON-RPC proxy and policy.
- `apps/smart-home-runtime/internal/workflow/`: published-flow registry and invocation client.
- `apps/smart-home-runtime/internal/runtime/`: Unix socket, registration, and health endpoints.
- `apps/smart-home-runtime/node-red/nexusgen-ai-trigger/`: first-party Node-RED node.
- `apps/smart-home-runtime/config/`, `scripts/`, `docker/`, `deploy/`, and `manifests/`: package delivery.

### Task 1: Implement the MCP policy gateway

**Files:**
- Create: `apps/smart-home-runtime/go.mod`
- Create: `apps/smart-home-runtime/internal/mcp/policy.go`
- Create: `apps/smart-home-runtime/internal/mcp/proxy.go`
- Test: `apps/smart-home-runtime/internal/mcp/proxy_test.go`

**Interfaces:**
- Produces `Proxy.Handle(context.Context, Request) Response`.
- `tools/list` filters upstream tools, adds Node-RED tools, and `tools/call` forwards allowed HA calls unchanged.

- [ ] Write a failing test that an upstream `ha_get_state` is retained, `ha_config_set_yaml` is hidden, and both Node-RED extension tools are listed.
- [ ] Run: `cd apps/smart-home-runtime && go test ./internal/mcp -run TestToolsList -v`; expected: FAIL because package is absent.
- [ ] Implement exact allowlist filtering, standard JSON-RPC method-not-found rejections, opaque upstream request/response passthrough, and namespaced Node-RED tool definitions.
- [ ] Run: `cd apps/smart-home-runtime && go test ./internal/mcp -v`; expected: PASS.
- [ ] Commit: `git add apps/smart-home-runtime/go.mod apps/smart-home-runtime/internal/mcp && git commit -m "feat: 增加智能家居 MCP 策略网关核心"`.

### Task 2: Implement registered workflow execution

**Files:**
- Create: `apps/smart-home-runtime/internal/workflow/registry.go`
- Create: `apps/smart-home-runtime/internal/workflow/service.go`
- Test: `apps/smart-home-runtime/internal/workflow/service_test.go`

**Interfaces:**
- Produces `Service.List(context.Context) ([]Definition, error)` and `Service.Run(context.Context, RunRequest) (RunResult, error)`.
- `Definition` contains stable ID, display name, input JSON Schema, and integer risk.

- [ ] Write failing tests for unknown-ID rejection and rejection of missing required object properties before the Node-RED invoker is called.
- [ ] Run: `cd apps/smart-home-runtime && go test ./internal/workflow -run TestRun -v`; expected: FAIL because package is absent.
- [ ] Implement exact ID registry, first-release object-schema validation (`type`, `properties`, `required`), and authenticated private HTTP invocation.
- [ ] Run: `cd apps/smart-home-runtime && go test ./internal/workflow -v`; expected: PASS.
- [ ] Commit: `git add apps/smart-home-runtime/internal/workflow && git commit -m "feat: 增加智能家居流程注册与受控执行"`.

### Task 3: Expose the Unix runtime

**Files:**
- Create: `apps/smart-home-runtime/internal/runtime/config.go`
- Create: `apps/smart-home-runtime/internal/runtime/server.go`
- Create: `apps/smart-home-runtime/cmd/gateway/main.go`
- Test: `apps/smart-home-runtime/internal/runtime/server_test.go`

**Interfaces:**
- Produces `POST /mcp`, `POST /v1/workflows/register`, `POST /v1/workflows/unregister`, and `GET /v1/status` on `/run/nas/smart-home/runtime.sock`.

- [ ] Write a failing test that workflow registration without its runtime bearer secret returns 401.
- [ ] Run: `cd apps/smart-home-runtime && go test ./internal/runtime -run TestRegisterRequiresRuntimeSecret -v`; expected: FAIL.
- [ ] Implement Unix HTTP serving and service-registry registration by reusing the Jackett runtime pattern; route MCP to Task 1 and registration to Task 2.
- [ ] Run: `cd apps/smart-home-runtime && go test ./...`; expected: PASS.
- [ ] Commit: `git add apps/smart-home-runtime/cmd apps/smart-home-runtime/internal/runtime && git commit -m "feat: 暴露智能家居网关运行时"`.

### Task 4: Add the Node-RED AI Flow Trigger

**Files:**
- Create: `apps/smart-home-runtime/node-red/nexusgen-ai-trigger/package.json`
- Create: `apps/smart-home-runtime/node-red/nexusgen-ai-trigger/nodes/ai-flow-trigger.js`
- Create: `apps/smart-home-runtime/node-red/nexusgen-ai-trigger/nodes/ai-flow-trigger.html`
- Test: `apps/smart-home-runtime/node-red/nexusgen-ai-trigger/test/ai-flow-trigger.test.js`

**Interfaces:**
- Consumes read-only JSON runtime configuration.
- Registers stable workflow IDs and sends gateway-authenticated object input as `msg.payload`.

- [ ] Write a failing Node-RED test proving a valid authenticated invocation emits `{payload: {scene: "night"}}`, while invalid authentication is rejected.
- [ ] Run: `cd apps/smart-home-runtime/node-red/nexusgen-ai-trigger && npm test`; expected: FAIL because package is absent.
- [ ] Implement editor fields for ID/name/schema/risk, deployment registration, close-time deregistration, bearer authentication, and `node.send`.
- [ ] Run: `cd apps/smart-home-runtime/node-red/nexusgen-ai-trigger && npm test`; expected: PASS.
- [ ] Commit: `git add apps/smart-home-runtime/node-red/nexusgen-ai-trigger && git commit -m "feat: 增加 Node-RED AI 流程触发节点"`.

### Task 5: Package and register the marketplace app

**Files:**
- Create: `apps/smart-home-runtime/config/install.defaults.json`
- Create: `apps/smart-home-runtime/scripts/{write_runtime_layout.py,render_compose.py,install-app.sh,start-runtime.sh,stop-runtime.sh,update-app.sh,uninstall-app.sh,build-package.sh}`
- Create: `apps/smart-home-runtime/docker/{Dockerfile.gateway,Dockerfile.node-red}`
- Create: `apps/smart-home-runtime/deploy/systemd/nas-smart-home-runtime.service`
- Create: `apps/smart-home-runtime/manifests/{app-store.json,agent-capabilities.json}`
- Test: `apps/smart-home-runtime/scripts/test_render_compose.py`

**Interfaces:**
- Produces a checksummed `smart-home-runtime_<version>.tar.gz`, a packaged manifest, fixed images, generated JSON state, and persistent HA/Node-RED volumes.

- [ ] Write a failing renderer test proving HA is loopback-bound while gateway has no published ports and rendered Compose contains neither `git clone` nor `npm install`.
- [ ] Run: `python3 -m unittest apps/smart-home-runtime/scripts/test_render_compose.py -v`; expected: FAIL.
- [ ] Implement fixed image/volume/network layout, random internal secret generation, Node-RED image preinstallation, lifecycle scripts, systemd service, installer archive build, and capability manifest.
- [ ] Run: `./scripts/build-app.sh smart-home-runtime && tar -tzf apps/smart-home-runtime/dist/smart-home-runtime_*.tar.gz`; expected: archive contains both Linux gateway binaries and Node-RED trigger source.
- [ ] Commit: `git add apps/smart-home-runtime && git commit -m "feat: 增加智能家居应用商店安装包"`.

## Self-Review

Tasks 1–3 cover MCP compatibility, policy, health, and application registration. Task 4 covers explicit user workflow publication. Task 5 covers fixed-artifact Docker delivery, persistent user state, capabilities, and package verification. No runtime fallback, Git installation, untyped state strings, or unbounded tool forwarding is permitted.

