# Marketplace App Capability Development Protocol

本文档面向 Marketplace 应用开发者，说明应用如何声明、实现、暴露和测试 NexusGen 能力接口。这里的能力是安装应用后进入系统能力注册表的可调用功能，例如生图、转码、OCR、下载引擎、外部 MCP 代理或受控 Agent 运行时。

本地开发、设备联调和发布环境的差异见
[`APP_ENVIRONMENT_CONTRACT.md`](APP_ENVIRONMENT_CONTRACT.md)。涉及文件读取、artifact 保存、能力调用模拟和队列行为时，应用必须使用该环境契约，不得直接依赖开发机路径或宿主 NAS socket。

## 设计目标

Marketplace 应用必须通过显式 manifest 声明能力。系统只根据声明、安装状态、用户权限和暴露策略注册能力，不允许通过隐藏脚本、隐式技能注入、宿主目录扫描或临时环境变量把功能塞进 Agent。

能力接入分为三层：

- 应用声明：`manifests/app-store.json` 中的 `agentCapabilities`。
- 应用实现：应用容器或 Unix socket 提供受控 HTTP endpoint。
- 系统暴露：NexusGen 将能力注册为 AI tools 和 `/api/capabilities` API。

生产者应用不得把能力硬绑定到某个具体 Agent runtime。应用只声明自己提供的
`domain`、`catalog`、权限和 endpoint；Hermes 这类消费者 runtime 通过
`runtimeToolAccess` 声明自己允许的 capability intent、domain、tool、权限和风险等级。NexusGen 在
运行时动态匹配，因此先安装 runtime、后安装能力应用也能获得新能力。

## Manifest 字段

应用需要在 `app-store.json` 顶层声明 `agentCapabilities`。每个能力对应一个可调用工具。

```json
{
  "agentCapabilities": [
    {
      "id": "image.generate",
      "name": "Generate Image",
      "description": "Generate an image from a prompt.",
      "category": "media",
      "domain": "generation",
      "capabilityIntent": "image.generate",
      "version": "1.0.0",
      "enabled": true,
      "tags": ["image", "generation"],
      "catalog": {
        "operationKind": 7,
        "costClass": 3,
        "latencyClass": 3,
        "sideEffectLevel": 2,
        "outputFileTypes": ["image/png"]
      },
      "tool": {
        "toolName": "myAppGenerateImage",
        "endpoint": {
          "type": "http",
          "path": "/v1/tools/generate-image"
        },
        "inputSchema": {
          "type": "object",
          "properties": {
            "prompt": { "type": "string" },
            "aspectRatio": { "type": "string", "enum": ["1:1", "16:9", "9:16"] }
          },
          "required": ["prompt"]
        },
        "resultSchema": {
          "type": "object",
          "properties": {
            "artifacts": {
              "type": "array",
              "items": {
                "type": "object",
                "properties": {
                  "mimeType": { "type": "string" },
                  "url": { "type": "string" }
                }
              }
            }
          }
        },
        "requiredPermissions": ["app_tool_call", "file_write"],
        "timeoutMs": 120000,
        "requiresConfirmation": false,
        "authPolicy": "nexusgen_user",
        "isolationMode": "delegated_sandbox",
        "socketTransport": "http"
      }
    }
  ]
}
```

### 字段说明

`id` 是应用内稳定能力 ID。升级版本时不能随意改变，否则系统会认为这是新能力。

`capabilityIntent` 是跨应用的能力契约，不是 provider 工具名。LLM 和一方
runtime 可以选择稳定工具或 intent；系统再把 `image.generate` 解析到当前已安装、
可用且有权限的 provider，例如 `sensenovaGenerateImage`。生产者应用不得把自己的
`toolName` 写成系统内置工具名来抢占入口，应该使用应用私有工具名，并声明对应
`capabilityIntent`。

`domain` 是通用能力域，消费者 runtime 应按 domain 做能力发现策略。当前常用
值包括 `file`、`media`、`download`、`generation` 等，不要使用应用名或 runtime
名作为 domain。

`catalog` 使用数字枚举描述操作类型、成本、延迟和副作用。高成本或高延迟能力会
默认进入异步队列治理。

`tool.toolName` 是 NexusGen 对外暴露的工具名。它必须全局稳定，并且不能复用已有工具名表达不同语义。

`tool.endpoint.path` 是应用实现的 HTTP 路径。路径必须以单个 `/` 开头，不能包含 `.` 或 `..` 路径段。

`tool.inputSchema` 和 `tool.resultSchema` 使用 JSON Schema object。Schema 是模型工具调用、API 校验、UI 表单和文档生成的共同契约。

`tool.requiredPermissions` 必须只使用系统支持的权限枚举：

```text
file_read
file_write
file_delete
media_read
app_manage
app_tool_call
external_mcp_call
network_request
shell_run
system_admin
```

`tool.authPolicy` 可选值：

- `nexusgen_user`：由 NexusGen 带用户上下文调用，是常规应用能力的默认值。
- `app_internal`：只允许应用内部或系统内部调用，用户态 Agent 和用户 API 不直接调用。

`tool.isolationMode` 当前应用能力必须使用 `delegated_sandbox`。外部 provider 不能声明为进程内可信执行。

`tool.socketTransport` 可选值：

- `http`：NexusGen 通过应用容器 HTTP endpoint 调用。
- `unix_http`：NexusGen 通过受控 Unix socket 调用；此时必须声明 `tool.socketPath`。

## 本地安装器与升级协议

大型 runtime 应用必须把安装器包、运行时代码、模型资产、workspace 和 Docker 镜像分层处理。升级应用版本时，不允许要求用户先卸载再重装；卸载重装会导致巨大镜像、模型或 runtime 资产重复准备，且容易破坏用户已有任务状态。

`component` 中的一方本地安装器字段：

```json
{
  "component": {
    "installerRoot": "/opt/nas-stack/app-installers/example-runtime",
    "appRoot": "/opt/nas-stack/apps/example-runtime",
    "installScript": "scripts/install-app.sh",
    "continueScript": "scripts/continue-install.sh",
    "updateScript": "scripts/update-app.sh",
    "uninstallScript": "scripts/uninstall-app.sh",
    "installerPackageUrl": "https://example.invalid/example-runtime.tar.gz",
    "installerPackageSha256": "64-char-lowercase-sha256",
    "installerPackageVersion": "202606",
    "installerPackageArchiveType": 1
  }
}
```

脚本语义：

- `installScript`：首次安装。可以复制运行时代码、安装 systemd、准备镜像和检查模型资产。
- `continueScript`：继续未完成安装。用于模型下载完成后继续启动，不得清理已下载资产。
- `updateScript`：应用版本升级。只替换应用运行时代码、manifest、skill 和服务定义，必须保留模型目录、workspace、任务状态、下载缓存和已有 Docker 镜像。
- `uninstallScript`：卸载。默认只删除应用运行态；只有用户选择深度清理时才删除应用专属镜像或资产。

脚本参数统一为：

```bash
--source-root <path>
--install-root <path>
```

### Docker 时区契约

应用市场安装的 Docker runtime 必须继承 NAS 系统时区。基础安装包会在 `/etc/nas/nas.env` 写入 `NAS_TIMEZONE`；如果宿主机能读取系统时区，则使用宿主机时区，否则默认 `Asia/Shanghai`。应用市场后端在创建容器和执行本地安装器脚本时统一注入 `NAS_TIMEZONE` 与 `TZ`，应用不得自行硬编码其它默认时区。

由 Store 直接创建的 Docker 应用不需要额外配置，容器环境会自动包含：

```bash
NAS_TIMEZONE=<system-timezone>
TZ=<system-timezone>
```

使用本地安装器或 `docker compose` 的应用，compose 文件必须显式复用统一时区变量：

```yaml
x-nas-timezone-env: &nas-timezone-env
  NAS_TIMEZONE: ${NAS_TIMEZONE:-Asia/Shanghai}
  TZ: ${NAS_TIMEZONE:-Asia/Shanghai}

services:
  app-runtime:
    environment:
      <<: *nas-timezone-env
```

如果应用确实需要与 NAS 系统不同的业务时区，必须在 manifest 或安装文档中声明原因，并作为应用自身配置项暴露给用户；不得在安装脚本中静默覆盖 `NAS_TIMEZONE` 或 `TZ`。

脚本状态文件必须写入系统指定状态目录，使用数字枚举表达状态，不使用自然语言作为机器可读状态：

```json
{
  "schema_version": 1,
  "component_id": "ai.example-runtime",
  "install_status": 2,
  "reason": 0,
  "phase": 8,
  "progress_percent": 100,
  "detail_code": 0,
  "updated_at": "2026-06-04T00:00:00Z",
  "install_root": "/opt/nas-stack/apps/example-runtime"
}
```

`install_status`：

- `1`：安装或升级中。
- `2`：已安装并处于 staged/stopped。
- `3`：模型或外部资产待准备。
- `4`：失败。
- `5`：运行中。

`phase`：

- `1`：排队或准备。
- `2`：复制或替换文件。
- `3`：激活 skill/capability 资源。
- `4`：安装或刷新服务。
- `5`：准备镜像/资产。
- `6`：等待模型资产。
- `7`：启动或重启 runtime。
- `8`：完成。
- `9`：失败。

升级脚本必须满足：

- 不执行 `docker image rm`。
- 不删除模型目录、workspace、下载缓存和任务数据库。
- 不把本来停止的 runtime 拉起；如升级前处于运行态，升级后可以恢复运行。
- 先停止旧 runtime，再原子替换 `appRoot`，失败时应尽量回滚旧 `appRoot`。
- 升级完成后重新安装服务定义并重新激活 skill；NexusGen 会在安装器返回后刷新 capability registry。

NexusGen 更新流程：

1. 应用市场发布新 `version` 或 `installerPackageVersion`。
2. NAS 端发现 `installedVersion != latestVersion`，前端显示更新按钮。
3. 用户点击更新，调用 `POST /api/store/apps/{id}/update`。
4. 本地安装器应用必须通过 `updateScript` 完成增量升级。
5. 后端写入新的 `installedVersion` 并刷新 agent/capability 工具发现。

## 应用 Endpoint 协议

能力 endpoint 接收 `POST` 请求，Content-Type 为 `application/json`。

HTTP transport 的请求体：

```json
{
  "name": "generateImage",
  "arguments": {
    "prompt": "A product poster for a NAS device",
    "aspectRatio": "1:1"
  },
  "context": {
    "userId": "user-id"
  }
}
```

Unix HTTP transport 的请求体直接是调用参数：

```json
{
  "prompt": "A product poster for a NAS device",
  "aspectRatio": "1:1"
}
```

应用必须返回 JSON object。成功响应建议包含业务结果，不需要额外包一层 `ok`，但可以保留领域内状态字段。

```json
{
  "artifacts": [
    {
      "mimeType": "image/png",
      "url": "/api/generated-artifacts/example.png"
    }
  ]
}
```

失败时返回非 2xx 状态码，并返回结构化错误：

```json
{
  "error": {
    "code": 1001,
    "message": "prompt is required"
  }
}
```

错误码应使用数字或稳定枚举，不要让调用方依赖自然语言错误文本判断状态。

## Edge Proxy 入口协议

有网页入口、HTTP 控制台、dashboard 或 iframe 嵌入页面的 Marketplace 应用，必须显式声明并注册 edge-proxy 路由。不要假设应用只要暴露宿主端口，云端入口、App 模式或 iframe 就能自动访问到它。

默认嵌入入口是同源 basePath：

```text
/apps/<app-id>/
```

edge-proxy 根据 `/apps/<app-id>/` 解析目标应用，并在转发给上游时剥离该前缀：

```text
/apps/agent.hermes-runtime/              -> upstream /
/apps/agent.hermes-runtime/v1/status     -> upstream /v1/status
```

这条链路不依赖 Service Worker，因此适用于 LAN HTTP IP 访问。Service Worker 只能作为 HTTPS 或 localhost 下的 header 注入增强，不得作为 Marketplace Web 应用嵌入的基础路由能力。

edge-proxy 当前支持两种上游发现方式：

- 静态上游：`nas_nexusgen_edge.service_upstreams` 和 `/var/lib/nas/edge-proxy.d/*.json` 片段。
- 动态容器索引：Docker container labels，包括 `com.nexusgen.store.app_id`、`com.nexusgen.store.user_id`、`com.nexusgen.store.web_port`。

由 NexusGen Store 后端直接创建的普通 Docker 应用可以使用动态容器索引。使用自带安装器、`docker compose` 或 systemd 管理的应用不会自动获得这些 labels，必须在启动时写入 edge-proxy 片段。

### 路由片段

本地安装器应用启动时应写入：

```text
/var/lib/nas/edge-proxy.d/<app-id>.json
```

示例：

```json
{
  "service_upstreams": {
    "agent.hermes-runtime": {
      "host": "127.0.0.1",
      "port": 38645
    },
    "hermes-agent-runtime": {
      "host": "127.0.0.1",
      "port": 38645
    }
  }
}
```

片段规则：

- 文件名必须稳定，建议使用 `<app-id>.json`。
- `service_upstreams` 的 key 必须使用稳定服务名，不要使用容器 ID、临时端口名或自然语言标题。
- `host` 和 `port` 指向应用在宿主可访问的本地入口。若应用只绑定 `127.0.0.1`，edge-proxy 仍可转发。
- 启动脚本写入片段，停止脚本和卸载脚本删除片段。
- 更新脚本替换运行时代码后，必须重新安装或重写片段。
- edge-proxy 默认周期扫描 `/var/lib/nas/edge-proxy.d`，应用不应要求重启 edge-proxy。

### 调用方式

调用方通过 edge-proxy 访问指定应用时，推荐使用同源 basePath：

```http
GET /apps/agent.hermes-runtime/
```

edge-proxy 会按路径中的 app id 解析上游，然后剥离 `/apps/agent.hermes-runtime` 前缀转发。应用页面内资源和 API 应支持非根路径部署，优先使用相对路径或运行时 base path：

```html
<script src="./assets/app.js"></script>
```

```js
fetch(new URL('api/status', window.location.href))
```

不要在 basePath-compatible 应用里写死站点根路径：

```html
<script src="/assets/app.js"></script>
```

```js
fetch('/api/status')
```

HTTP API 调试或非 iframe 请求也可以带服务标识 header：

```http
GET /
x-nas-service: agent.hermes-runtime
```

edge-proxy 会按 `x-nas-service` 解析上游，然后转发到对应 `service_upstreams`。没有 `/apps/<app-id>/` 前缀、也没有 `x-nas-service` 的普通 `/` 请求仍走默认 `web` 服务，不会自动进入某个 Marketplace 应用。

云端 iframe、LAN Web 和 App 模式打开应用时，必须优先使用同源 `/apps/<app-id>/`。推荐做法：

- App Store 返回应用的 service key 或 launch metadata。
- Web 端和 App 端统一打开 `/apps/<app-id>/`。
- iframe 使用 edge-proxy 同源 URL，而不是直接暴露宿主 `127.0.0.1:<port>`。
- Service Worker 只用于可用环境下的 header 注入增强。

不可改造的三方 Web 应用如果要求根路径运行，可以声明为 root-origin-required surface，由系统使用独立端口、独立 origin、重写代理或远程浏览器模式处理。不要把所有三方页面强行挂到 basePath 下。

### 验证

安装并启动后，应至少验证：

```bash
curl http://127.0.0.1/apps/agent.hermes-runtime/
```

预期返回应用网页的 `2xx` 响应。测试时也要确认：

- `/var/lib/nas/edge-proxy.d/<app-id>.json` 存在且 JSON 合法。
- 应用停止后该片段被删除。
- `curl -H 'x-nas-service: agent.hermes-runtime' http://127.0.0.1/` 也能作为调试入口返回 `2xx`。
- edge-proxy 不需要 Docker daemon 全局 mirror、宿主 Docker socket 或应用内部网络权限才能转发。

## 系统能力 API

安装成功后，NexusGen 会把应用能力注册到能力注册表。其他软件通过以下 API 调用能力。

### 列出能力

```http
GET /api/capabilities
```

返回当前用户可发现、可通过用户 API 调用的能力。

### 获取能力详情

```http
GET /api/capabilities/{capabilityId}
```

### 调用能力

```http
POST /api/capabilities/{capabilityId}/invoke
Content-Type: application/json
```

同步调用：

```json
{
  "mode": 1,
  "arguments": {
    "prompt": "A clean app icon for a photo tool"
  }
}
```

异步调用：

```json
{
  "mode": 2,
  "arguments": {
    "prompt": "A clean app icon for a photo tool"
  }
}
```

`mode` 使用数字枚举：

- `1`：同步执行。
- `2`：异步入队。

未传 `mode` 时，系统根据能力执行策略选择同步或异步。高耗时、高成本能力应该默认异步。

### 查询 Job

```http
GET /api/capabilities/-/jobs
GET /api/capabilities/-/jobs/{jobId}
```

Job 状态使用数字枚举：

- `1`：queued
- `2`：running
- `3`：succeeded
- `4`：failed
- `5`：cancelled

## 暴露策略

应用开发者不能假设声明能力后就会被所有入口暴露。系统会基于权限、风险、调用方身份和运行状态裁剪能力。

`agentCapabilityExtensions` 是生产者侧元数据，只能描述能力集合、domain 和是否需要
技能注入；不能列出 `hermes-agent`、`local-agent` 这类具体消费者作为硬绑定目标。
消费者 runtime 使用自己的 `runtimeToolAccess` 控制接入。

消费者 runtime 的通用策略示例：

```json
{
  "runtimeToolAccess": {
    "schemaVersion": 1,
    "defaultMode": 1,
    "allowedIntents": ["image.generate", "image.edit"],
    "allowedDomains": ["generation"],
    "allowedToolNames": [],
    "deniedToolNames": ["executeShellCommand"],
    "deniedPermissions": ["file_delete", "shell_run", "system_admin"],
    "maxRiskLevel": 3,
    "requiresUserConfirmation": true
  }
}
```

`defaultMode` 使用数字枚举：

- `1`：默认拒绝，只允许 `allowedIntents`、`allowedDomains` 或 `allowedToolNames` 命中的能力。
- `2`：默认允许，再通过 denied 列表和风险等级裁剪。

推荐暴露规则：

- 只读查询能力可以进入 AI tools 和用户 API。
- 写入文件、生成资产、创建任务类能力可以进入 AI tools 和用户 API，但需要明确权限。
- 删除、覆盖、批量修改能力必须声明 `requiresConfirmation`。
- `shell_run`、`system_admin`、宿主 Docker 操作不能默认进入 AI tools。
- `app_internal` 能力不能由用户态 Agent 直接调用。
- 公网请求能力必须声明 `network_request`。
- 外部 MCP 代理必须声明 `external_mcp_call`。

## 队列规范

以下能力应设计为异步：

- 生图、视频生成、转码、OCR 批处理。
- 大文件下载、索引、压缩、批量导入。
- 外部服务调用且耗时不可预测的能力。

异步能力 endpoint 本身可以仍然是普通 HTTP endpoint，由 NexusGen job worker 调用。应用不需要自己实现全局队列，但应用内部可以实现 provider 级队列以保护资源。

应用返回的结果应包含可持久化 artifact 引用。不要直接返回超大 base64 字符串。推荐返回已登记的 artifact URL、文件 ID 或导出草稿 ID。

## 安全边界

应用不得要求以下宿主访问：

- 宿主 Docker socket。
- 原始 NAS 数据盘全量挂载。
- 原始 NAS service sockets。
- 未经用户授权的文件路径。

文件访问必须通过 NexusGen 授权、file-gateway、附件复制或系统提供的受控 artifact 保存流程完成。

## 开发检查清单

发布前检查：

- `agentCapabilities` 中每个 `id` 和 `toolName` 稳定且不冲突。
- `inputSchema` 覆盖所有必填参数。
- `requiredPermissions` 最小化，没有多申请权限。
- 高风险能力设置 `requiresConfirmation`。
- 慢能力支持异步调用，结果可通过 job 查询。
- endpoint 只接受声明 schema 内的参数，不依赖隐藏环境变量或隐式默认路径。
- 错误响应使用稳定 code。
- 不返回未脱敏的内部路径、密钥、token 或容器环境。
- 安装、启动、停止、升级后能力仍可被注册表正确发现。

## 最小实现示例

应用内 HTTP handler 可以按以下契约处理：

```ts
app.post("/v1/tools/generate-image", async (req, res) => {
  const body = req.body;
  const args = body.arguments && typeof body.arguments === "object"
    ? body.arguments
    : {};
  const prompt = String(args.prompt || "").trim();
  if (!prompt) {
    res.status(400).json({ error: { code: 1001, message: "prompt is required" } });
    return;
  }

  const artifact = await generateImageDraft({ prompt });
  res.json({
    artifacts: [
      {
        mimeType: artifact.mimeType,
        url: artifact.url
      }
    ]
  });
});
```

这个 endpoint 只表达应用能力本身；鉴权、能力发现、用户权限、AI tools 暴露、异步 job 和审计由 NexusGen 负责。
