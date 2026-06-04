# Marketplace App Capability Development Protocol

本文档面向 Marketplace 应用开发者，说明应用如何声明、实现、暴露和测试 NexusGen 能力接口。这里的能力是安装应用后进入系统能力注册表的可调用功能，例如生图、转码、OCR、下载引擎、外部 MCP 代理或受控 Agent 运行时。

## 设计目标

Marketplace 应用必须通过显式 manifest 声明能力。系统只根据声明、安装状态、用户权限和暴露策略注册能力，不允许通过隐藏脚本、隐式技能注入、宿主目录扫描或临时环境变量把功能塞进 Agent。

能力接入分为三层：

- 应用声明：`manifests/app-store.json` 中的 `agentCapabilities`。
- 应用实现：应用容器或 Unix socket 提供受控 HTTP endpoint。
- 系统暴露：NexusGen 将能力注册为 AI tools 和 `/api/capabilities` API。

## Manifest 字段

应用需要在 `app-store.json` 顶层声明 `agentCapabilities`。每个能力对应一个可调用工具。

```json
{
  "agentCapabilities": [
    {
      "id": "image.generate",
      "name": "Generate Image",
      "description": "Generate an image from a prompt.",
      "category": "ai_generation",
      "version": "1.0.0",
      "enabled": true,
      "tags": ["image", "generation"],
      "tool": {
        "toolName": "generateImage",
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
