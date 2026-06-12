# Call Integration Guide

本文档说明应用市场组件如何接入本地模拟器、设备联调和生产环境的调用链。文档只
描述协议形状和接入边界，示例使用 `example.*` 占位能力，不列出任何真实系统能力
清单、内部工具名或业务能力细节。

当前系统公开支持的能力域、能力意图、内置工具名保留表和打包前兼容检查，见
[SUPPORTED_CAPABILITY_CONTRACT.md](./SUPPORTED_CAPABILITY_CONTRACT.md)。

## 接入角色

| 角色 | 责任 | 允许依赖 |
| --- | --- | --- |
| Producer app | 提供一个或多个能力 | app manifest、受控 endpoint、broker 请求 |
| Runtime app | 动态发现并调用能力 | runtime access API、MCP adapter、runtime policy |
| Model runtime | 提供 OpenAI-compatible 推理接口 | 模型 endpoint、模型名、上游鉴权 |
| Local simulator | 单机开发时模拟 broker | fixture、artifact draft、本地 HTTP provider |

同一个组件可以同时是 producer 和 runtime，但两种职责必须分开实现。Producer 不应
知道某个具体 runtime 的名字；runtime 也不应直接调用 producer 容器或 socket。

## 调用面

应用侧只接入四类稳定调用面：

```text
File read
  POST /v1/files/read

Artifact draft
  POST /v1/artifacts/create

Capability invoke
  POST /v1/capabilities/invoke
  GET  /v1/jobs/{jobId}

Runtime access / MCP
  GET  /api/capabilities/-/runtime-access/{runtimeInstallId}
  POST /api/capabilities/-/runtime-access/{runtimeInstallId}/{capabilityId}/invoke
  POST /api/mcp/{runtimeInstallId}
```

本地模拟器、设备 staging 和生产环境必须保持相同请求/响应结构。差异只能发生在
provider 实现、fixture 数据和部署配置中。

## Producer App 接入

Producer app 通过 manifest 声明能力，再通过受控 endpoint 执行能力。

manifest 中应声明：

```json
{
  "agentCapabilities": [
    {
      "id": "example.lookup",
      "domain": "example",
      "executionMode": 1,
      "riskLevel": 1,
      "requiredPermissions": ["file_read"]
    }
  ]
}
```

字段约束：

| 字段 | 要求 |
| --- | --- |
| `id` | 稳定能力 ID，示例文档使用 `example.*`，真实 ID 不写入公开开发文档 |
| `domain` | 粗粒度能力域，用于 runtime policy 过滤 |
| `executionMode` | 数字枚举，`1` 同步，`2` 异步，`3` 入队等待 |
| `riskLevel` | 数字等级，不用文本状态 |
| `requiredPermissions` | 最小权限集合 |

Producer 执行时不得：

- 读取宿主文件路径。
- 写用户文件区。
- 访问其他应用 socket。
- 用环境变量暗改权限或风险等级。
- 为某个 runtime 写专属调用逻辑。

Producer 需要文件输入时，只接受 `fileRef`：

```json
{
  "fileRef": {
    "id": "fixture-document-1"
  }
}
```

Producer 需要输出文件时，先创建 artifact draft：

```json
{
  "name": "result.bin",
  "mimeType": "application/octet-stream",
  "source": {
    "type": 1,
    "path": "outputs/result.bin"
  }
}
```

## Runtime App 接入

Runtime app 不维护静态工具列表。启动或每次会话前，通过 runtime access 获取当前
可用能力：

```http
GET /api/capabilities/-/runtime-access/{runtimeInstallId}
```

返回结构：

```json
{
  "runtimeInstallId": "runtime.example",
  "capabilities": [
    {
      "id": "example.lookup",
      "name": "Example Lookup",
      "domain": "example",
      "description": "Fixture-backed lookup capability.",
      "executionMode": 1,
      "riskLevel": 1,
      "inputSchema": {
        "type": "object"
      }
    }
  ]
}
```

Runtime 调用能力：

```http
POST /api/capabilities/-/runtime-access/{runtimeInstallId}/{capabilityId}/invoke
Content-Type: application/json
```

```json
{
  "arguments": {
    "query": "example"
  }
}
```

Runtime 必须把以下事情交给 mediated API：

- 权限过滤。
- 可见能力过滤。
- 队列治理。
- artifact draft 交付。
- 工具审计。
- provider 可用性判断。

Runtime 不得把生产者应用地址、socket、容器名、内部文件路径写死到自身配置中。

## MCP Client 接入

支持 MCP 的 runtime 使用同一套能力内核，只是协议换成 MCP：

```http
POST /api/mcp/{runtimeInstallId}
```

初始化：

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "initialize",
  "params": {
    "protocolVersion": "2025-03-26"
  }
}
```

列工具：

```json
{
  "jsonrpc": "2.0",
  "id": 2,
  "method": "tools/list",
  "params": {}
}
```

调用工具：

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "method": "tools/call",
  "params": {
    "name": "example.lookup",
    "arguments": {
      "query": "example"
    }
  }
}
```

MCP 返回中，UI 和业务结构读取 `structuredContent`；`content` 只作为人类可读摘要：

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "result": {
    "isError": false,
    "content": [
      {
        "type": "text",
        "text": "Lookup completed."
      }
    ],
    "structuredContent": {
      "items": []
    }
  }
}
```

## AI Model 接入

模型调用和能力调用是两条不同链路：

```text
Model call
  runtime -> OpenAI-compatible model endpoint

Capability call
  runtime -> runtime access or MCP -> capability core/provider
```

模型 endpoint 只负责推理，不承担文件权限、artifact 保存、能力队列或工具审计。
能力调用不得通过模型 endpoint 旁路实现。

单机开发时可以组合：

```text
OPENAI_BASE_URL=http://127.0.0.1:8000/v1
MODEL_ID=dev-chat-model
MCP_ENDPOINT=http://127.0.0.1:39080/api/mcp/runtime.example
```

生产环境中，模型配置归模型 runtime 或 AI gateway 管理；应用市场组件只读取明确
注入的 endpoint 和模型名，不把 provider secret 写入 manifest。

## Local HTTP Provider

本地模拟器支持把某个 fixture capability 转发到开发者本机 HTTP 服务：

```json
{
  "example.lookup": {
    "domain": "example",
    "providerKind": 2,
    "endpoint": "http://127.0.0.1:39100/invoke",
    "timeoutSeconds": 30
  }
}
```

本地 provider 请求体：

```json
{
  "arguments": {
    "query": "example"
  }
}
```

本地 provider 响应体必须是 JSON object：

```json
{
  "summary": "Lookup completed.",
  "items": []
}
```

Local HTTP provider 仅用于单机开发，不得写入发布包默认配置。

## 错误与状态

错误码使用稳定数字，不用文本表达状态：

| code | 含义 |
| --- | --- |
| `1001` | bad request |
| `1002` | unauthorized |
| `1003` | forbidden |
| `1004` | not found |
| `1005` | provider unavailable |
| `1006` | payload too large |
| `1007` | upstream error |

Job 状态使用数字枚举：

| status | 含义 |
| --- | --- |
| `1` | queued |
| `2` | running |
| `3` | succeeded |
| `4` | failed |
| `5` | cancelled |

## 脱敏规则

公开开发文档中只写协议和示例，不写真实能力清单：

- 能力 ID 使用 `example.*`。
- runtime ID 使用 `runtime.example`。
- 域名使用 `example` 或抽象 domain。
- endpoint 使用 localhost 或占位 URL。
- API key 留空或写占位符。
- 不列真实工具名、真实 provider、真实业务能力、真实内部 socket。

真实 manifest、真实 capability registry 和真实 runtime policy 只存在于源码、安装包
或受控部署配置中，不复制到公共接入说明里。
