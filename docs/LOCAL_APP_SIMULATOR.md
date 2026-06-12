# Local App Simulator

本文档定义第一方应用市场组件的单机开发模拟器。它用于开发者本机调试
Marketplace 应用、能力应用和 Agent runtime，不要求安装主体系统。

模拟器不是第二套主体系统。它只实现应用开发需要依赖的稳定协议边界：

```text
Marketplace app or runtime
  -> local App Broker simulator
  -> fixture file provider
  -> local artifact draft store
  -> fixture or local HTTP capability provider
  -> MCP runtime access adapter
```

## 适用范围

使用模拟器开发以下组件：

- Docker App capability。
- Agent runtime。
- 需要读取用户文件引用、生成 artifact draft、调用其他能力的应用。

不使用模拟器做以下事情：

- 启动完整 NAS 主体系统。
- 直接挂载 NAS 数据盘。
- 访问 `/run/nas` 原始 socket。
- 访问 Docker socket。
- 通过隐藏环境变量改变权限模型。

## 启动

从 `first-party-marketplace-apps` 根目录运行：

```bash
./scripts/run-local-broker.sh ./devkit/examples/local-app-broker.example.json
```

默认监听：

```text
http://127.0.0.1:39080
```

配置中的 `broker.token` 非空时，请求必须带：

```http
Authorization: Bearer dev-only-token
```

健康检查：

```bash
curl http://127.0.0.1:39080/healthz
```

## 配置文件

每个应用使用显式配置文件，不使用隐式环境变量默认值。推荐放在应用自己的
`dev/local-app-broker.json`，但该文件不得进入发布包。

最小结构：

```json
{
  "schemaVersion": 1,
  "mode": 1,
  "appId": "runtime.example",
  "runtimeInstallId": "runtime.example",
  "user": {
    "userId": "dev-user",
    "role": 1,
    "permissions": ["file_read", "file_write", "app_tool_call"]
  },
  "broker": {
    "host": "127.0.0.1",
    "port": 39080,
    "token": "dev-only-token"
  },
  "fixtures": {
    "fileRoot": "./fixtures/files",
    "artifactRoot": "./artifacts",
    "workspaceRoot": "./workspace",
    "maxArtifactBytes": 33554432,
    "files": {
      "fixture-document-1": {
        "path": "readme.txt",
        "name": "readme.txt",
        "mimeType": "text/plain"
      }
    }
  },
  "capabilities": {}
}
```

`mode` 使用数字枚举：

| 值 | 名称 |
| --- | --- |
| `1` | local simulator |
| `2` | device staging |
| `3` | release production |

模拟器只接受 `mode=1`。设备联调和生产发布必须走真实 mediated API。

## 文件读取

应用拿到的是 `fileRef`，不是本机路径。所有可读 fixture 必须在
`fixtures.files` 里显式注册，避免把任意本机路径变成开发期暗门。

请求：

```http
POST /v1/files/read
Content-Type: application/json
Authorization: Bearer dev-only-token
```

```json
{
  "fileRef": {
    "id": "fixture-document-1"
  },
  "range": {
    "offset": 0,
    "limit": 1048576
  }
}
```

响应：

```json
{
  "file": {
    "id": "fixture-document-1",
    "name": "readme.txt",
    "mimeType": "text/plain",
    "size": 72,
    "offset": 0,
    "dataBase64": "..."
  }
}
```

权限不足时返回稳定数字错误码：

```json
{
  "error": {
    "code": 1003,
    "message": "missing permission: file_read"
  }
}
```

## Artifact Draft

应用生成文件后写入 artifact draft，不直接写用户文件区。

```http
POST /v1/artifacts/create
```

本地 workspace 文件：

```json
{
  "name": "result.html",
  "mimeType": "text/html",
  "source": {
    "type": 1,
    "path": "result.html"
  }
}
```

`source.type` 使用数字枚举：

| 值 | 名称 |
| --- | --- |
| `1` | workspace file |
| `2` | remote URL |
| `3` | inline payload |

当 `type=1` 时，`source.path` 必须位于 `fixtures.workspaceRoot` 内。模拟器会把
文件复制到 `fixtures.artifactRoot`，并返回 draft URL：

```json
{
  "artifact": {
    "id": "artifact-...",
    "name": "result.html",
    "mimeType": "text/html",
    "size": 1234,
    "url": "/api/generated-artifacts/download/artifact-..."
  }
}
```

## Capability 调用

本地能力由配置文件里的 `capabilities` 提供。能力定义示例：

```json
{
  "example.lookup": {
    "name": "Example Lookup",
    "domain": "example",
    "description": "Fixture-backed lookup capability.",
    "providerKind": 1,
    "executionMode": 1,
    "availability": 1,
    "riskLevel": 1,
    "fixtureResult": {
      "summary": "Local simulator returned one fixture item."
    }
  }
}
```

`providerKind` 使用数字枚举：

| 值 | 名称 |
| --- | --- |
| `1` | fixture response |
| `2` | local HTTP provider |
| `3` | unavailable provider |

同步调用：

```http
POST /v1/capabilities/invoke
```

```json
{
  "capabilityId": "example.lookup",
  "mode": 1,
  "arguments": {
    "query": "readme"
  }
}
```

异步调用使用 `mode=2`，返回 job：

```json
{
  "job": {
    "id": "job-...",
    "status": 3,
    "capabilityId": "example.lookup"
  }
}
```

`job.status` 使用数字枚举：

| 值 | 名称 |
| --- | --- |
| `1` | queued |
| `2` | running |
| `3` | succeeded |
| `4` | failed |
| `5` | cancelled |

查询 job：

```http
GET /v1/jobs/{jobId}
```

## Runtime Access

Agent runtime 不应固化工具列表。模拟器提供与正式环境一致的 runtime access 入口：

```http
GET /api/capabilities/-/runtime-access/{runtimeInstallId}
POST /api/capabilities/-/runtime-access/{runtimeInstallId}/{capabilityId}/invoke
```

如果配置了 `manifestPath`，模拟器会读取 manifest 中的 runtime 访问策略，并按
允许的 domain 过滤本地 capability。这样 runtime 在本地看到的工具集合与生产策略
保持同一套约束。

## MCP Adapter

标准 MCP runtime 使用：

```http
POST /api/mcp/{runtimeInstallId}
```

模拟器支持：

- `initialize`
- `ping`
- `tools/list`
- `tools/call`

`tools/list` 来自本地 capability registry；`tools/call` 调用同一个 provider。
这保证本地 MCP 调试和正式 runtime access 不分叉。

## Runtime 单机开发

Runtime 本地开发时，把 MCP 地址指向本地模拟器：

```text
MCP endpoint:    http://127.0.0.1:39080/api/mcp/runtime.example
Runtime access:  http://127.0.0.1:39080/api/capabilities/-/runtime-access/runtime.example
```

如果只测试 runtime 自身模型推理，模型调用仍按 runtime 的 OpenAI-compatible
配置走 `OPENAI_BASE_URL`。如果要测试平台能力工具，必须通过本地 MCP endpoint，
不要给 runtime 安装平台专用本地 tool plugin。

## 发布约束

发布包不得包含：

- `dev/local-app-broker.json`
- fixture 文件
- simulator 进程
- 本地 artifact 目录
- 开发机绝对路径

发布前检查：

- 所有文件输入都是 `fileRef`。
- 所有输出先进入 artifact draft。
- 本地 capability 与 manifest 声明一致。
- runtime 通过 runtime access 或 MCP 动态发现能力。
- staging 和 production 使用同一套 endpoint 请求/响应结构。
