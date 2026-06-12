# Supported Capability Contract

本文档列出当前系统对应用市场组件公开承诺的能力面。目标是让后续插件只要按本文档
声明 manifest、实现 provider endpoint、通过本地模拟器验证并打包，就能安装到
Nexus 系统后直接被 runtime access 和 MCP adapter 发现与调用，不需要再次做专用适配。

本文档只列对接需要依赖的稳定契约，不列内部 provider 地址、部署 socket、密钥、
数据库结构或真实客户环境配置。

## 对接原则

插件只对接以下公开边界：

- `agentCapabilities`：生产者应用声明自己提供什么能力。
- `runtimeToolAccess`：消费者 runtime 声明自己允许调用什么能力。
- Capability Core API：统一权限、队列、审计、artifact draft。
- MCP Adapter：把同一套能力暴露给标准 MCP runtime。
- Local App Simulator：单机开发时模拟同一套协议。

插件不得依赖：

- 内部服务容器名。
- 内部 Unix socket 路径。
- 内置工具 handler 名。
- 特定 runtime 名称。
- 真实系统能力清单之外的隐式工具。
- 环境变量隐藏开关改变权限、风险等级或文件访问策略。

## 支持的能力域

`domain` 是插件和 runtime 策略对齐的第一层契约。当前支持：

| domain | 用途 | 插件是否可声明 |
| --- | --- | --- |
| `library` | 文件库查询、聚合、检索类能力 | 可以，需只返回引用或摘要 |
| `todo` | 待办查询和写入类能力 | 可以，但需最小权限和确认策略 |
| `diary` | 日记/笔记类查询和写入 | 可以 |
| `file` | 文件读写、目录操作、草稿文件生成 | 谨慎，必须通过 fileRef/artifact |
| `media` | 图片、视频、音频读取或分析 | 可以 |
| `document` | PDF、Word、Excel、PPT、HTML 等文档生成 | 可以 |
| `memo` | 备忘录类查询和写入 | 可以 |
| `memory` | 用户活动记忆查询 | 谨慎，默认只读 |
| `download` | 下载、检索、任务状态类能力 | 可以，慢任务应异步 |
| `generation` | 图片、音频、视频等生成类能力 | 可以，高成本任务应异步 |

新插件应优先复用已有 domain。只有产品层明确新增能力类别时，才新增 domain。

## 支持的能力意图

`capabilityIntent` 用于跨应用能力替换和 runtime 动态匹配。当前公开支持：

| intent | 数字码 | 推荐 domain | 用途 |
| --- | --- | --- | --- |
| `image.generate` | `1001` | `generation` | 文生图或结构化图片生成 |
| `image.edit` | `1002` | `generation` | 图像编辑、局部重绘、风格转换 |
| `image.task.get` | `1003` | `generation` | 查询图片生成任务状态 |
| `torrent.search` | `2001` | `download` | 种子/资源搜索 |
| `torrent.runtime.status` | `2002` | `download` | 下载类 runtime 状态查询 |

如果插件提供这些能力，必须使用对应 `capabilityIntent`，这样已有 runtime 可以通过
domain 或 intent 自动发现它们。不要把 intent 写成某个 runtime 的专属名称。

自定义 intent 允许存在，但必须使用稳定命名空间，例如：

```text
vendor.product.operation
```

自定义 intent 不能覆盖上表中的语义。

## 当前内置工具面

以下是系统当前内置工具面。插件不应复用这些 `toolName`，避免和内置工具冲突。
插件可以声明相同 domain 或 capabilityIntent，让 runtime 根据策略动态发现。

表中枚举：

- `operationKind`: `1` Query, `2` Read, `3` Create, `4` Update, `5` Delete, `6` Move, `7` Generate, `8` Manage。
- `sideEffectLevel`: `1` None, `2` Draft, `3` Write, `4` Destructive, `5` External。
- 空值表示该内置 manifest 当前未显式声明；新插件必须显式声明。

| toolName | domain | operationKind | sideEffectLevel | capabilityIntent |
| --- | --- | --- | --- | --- |
| `searchLibrary` | `library` | `1` | `1` |  |
| `aggregateLibrary` | `library` | `1` | `1` |  |
| `readLocalFile` | `file` | `2` | `1` |  |
| `readLocalFileChunk` | `file` | `2` | `1` |  |
| `summarizeLocalFileChunk` | `file` | `2` | `1` |  |
| `reduceLocalFileSummaries` | `file` | `2` | `1` |  |
| `selectToolResultItems` | `file` | `2` | `1` |  |
| `writeLocalFile` | `file` | `3` | `2` |  |
| `generateHtml` | `file` | `7` | `2` |  |
| `createLocalFolder` | `file` | `3` | `3` |  |
| `renameLocalFile` | `file` | `4` | `3` |  |
| `renameLocalFolder` | `file` |  |  |  |
| `moveLocalFile` | `file` | `6` | `3` |  |
| `deleteLocalFile` | `file` | `5` | `4` |  |
| `deleteLocalFolder` | `file` |  |  |  |
| `readLocalImage` | `media` | `2` | `1` |  |
| `generatePdf` | `document` | `7` | `2` |  |
| `createDocumentDraft` | `document` | `7` | `2` |  |
| `appendDocumentDraftBlock` | `document` | `7` | `2` |  |
| `finalizeDocumentDraft` | `document` | `7` | `2` |  |
| `generateWord` | `document` | `7` | `2` |  |
| `generateExcel` | `document` | `7` | `2` |  |
| `generatePpt` | `document` | `7` | `2` |  |
| `generateImage` | `generation` | `7` | `2` | `image.generate` |
| `searchDownloads` | `download` | `1` | `1` |  |
| `createDownloadJob` | `download` | `3` | `3` |  |
| `commitDownloadJob` | `download` | `4` | `3` |  |
| `listDownloadJobs` | `download` | `1` | `1` |  |
| `pauseDownloadJob` | `download` | `4` | `3` |  |
| `resumeDownloadJob` | `download` | `4` | `3` |  |
| `deleteDownloadJob` | `download` | `5` | `4` |  |
| `createTodo` | `todo` | `3` | `3` |  |
| `searchTodos` | `todo` | `1` | `1` |  |
| `updateTodo` | `todo` | `4` | `3` |  |
| `deleteTodo` | `todo` | `5` | `4` |  |
| `deleteAllTodos` | `todo` |  |  |  |
| `createDiaryEntry` | `diary` |  |  |  |
| `searchDiaryEntries` | `diary` |  |  |  |
| `readDiaryEntry` | `diary` |  |  |  |
| `updateDiaryEntry` | `diary` |  |  |  |
| `deleteDiaryEntry` | `diary` |  |  |  |
| `deleteAllDiaryEntries` | `diary` |  |  |  |
| `searchMemos` | `memo` |  |  |  |
| `createMemo` | `memo` |  |  |  |
| `readMemo` | `memo` |  |  |  |
| `updateMemo` | `memo` |  |  |  |
| `deleteMemo` | `memo` |  |  |  |
| `listMemoTags` | `memo` |  |  |  |
| `listActivityMemory` | `memory` | `1` | `1` |  |

## App Capability Manifest

插件发布能力时，`app-store.json` 必须包含 `agentCapabilities`。最小结构：

```json
{
  "agentCapabilities": [
    {
      "id": "vendor.example.lookup",
      "name": "Example Lookup",
      "description": "Looks up example records.",
      "category": "example",
      "domain": "library",
      "capabilityIntent": "vendor.example.lookup",
      "version": "1.0.0",
      "enabled": true,
      "tags": ["lookup"],
      "catalog": {
        "operationKind": 1,
        "costClass": 1,
        "latencyClass": 1,
        "sideEffectLevel": 1
      },
      "tool": {
        "toolName": "vendor.example.lookup",
        "endpoint": {
          "type": "http",
          "path": "/v1/capabilities/lookup"
        },
        "socketTransport": "http",
        "inputSchema": {
          "type": "object",
          "properties": {
            "query": {
              "type": "string"
            }
          },
          "required": ["query"]
        },
        "resultSchema": {
          "type": "object"
        },
        "requiredPermissions": ["app_tool_call"],
        "timeoutMs": 30000,
        "requiresConfirmation": false,
        "authPolicy": "nexusgen_user"
      },
      "availabilityProbe": {
        "endpoint": {
          "type": "http",
          "path": "/healthz"
        },
        "socketTransport": "http",
        "timeoutMs": 3000,
        "cacheTtlMs": 30000
      }
    }
  ]
}
```

兼容要求：

- `id` 与 `tool.toolName` 全局稳定，不使用内置工具名。
- `domain` 必须来自“支持的能力域”。
- `capabilityIntent` 优先复用“支持的能力意图”；自定义时使用稳定命名空间。
- `tool.endpoint.type` 只支持 `http`。
- `tool.endpoint.path` 必须以 `/` 开头，不允许 `..` 路径段。
- `tool.socketTransport` 支持 `http` 和 `unix_http`。
- `tool.inputSchema` 必须是 JSON object。
- `tool.resultSchema` 推荐提供，方便 runtime UI 和 MCP 客户端稳定解析。
- `requiredPermissions` 必须最小化。
- 依赖外部账号、索引、模型、设备或服务时必须声明 `availabilityProbe`。

## Runtime Access Manifest

runtime 应通过 `runtimeToolAccess` 声明自己允许调用的能力，不写死 provider：

```json
{
  "runtimeToolAccess": {
    "schemaVersion": 1,
    "defaultMode": 1,
    "fileGatewayAccess": 2,
    "artifactSaveMode": 2,
    "allowedIntents": [
      "image.generate",
      "torrent.search"
    ],
    "allowedDomains": [
      "library",
      "file",
      "document",
      "generation",
      "download"
    ],
    "deniedToolNames": [
      "writeLocalFile"
    ],
    "deniedPermissions": [
      "shell_run",
      "system_admin"
    ],
    "maxRiskLevel": 4,
    "requiresUserConfirmation": true
  }
}
```

兼容要求：

- runtime 调用前必须通过 runtime access 或 MCP `tools/list` 动态发现能力。
- 不在 runtime 中固化 producer app 的容器名、端口、socket 或路径。
- `allowedDomains` 与 `allowedIntents` 是主要兼容轴。
- `deniedToolNames` 用于排除高风险或不适合该 runtime 的工具。
- `deniedPermissions` 用于兜住权限边界，不代替 provider 权限检查。

## Provider Endpoint Contract

插件 provider endpoint 接收 JSON object，并返回 JSON object。

推荐请求形状：

```json
{
  "arguments": {
    "query": "example"
  },
  "context": {
    "userId": "user-id",
    "requestId": "request-id"
  }
}
```

推荐成功响应：

```json
{
  "summary": "Lookup completed.",
  "items": [],
  "generatedArtifacts": {
    "items": []
  }
}
```

推荐错误响应：

```json
{
  "error": {
    "code": 1005,
    "message": "provider unavailable"
  }
}
```

Provider 不得返回宿主路径作为最终交付。文件输出必须变成 artifact draft。

## 枚举

### Provider Kind

| 值 | 名称 |
| --- | --- |
| `1` | Builtin |
| `2` | Internal MCP |
| `3` | External MCP |
| `4` | Docker App |

### Execution Mode

| 值 | 名称 |
| --- | --- |
| `1` | Sync |
| `2` | Async |
| `3` | SyncWait |

### Job Status

| 值 | 名称 |
| --- | --- |
| `1` | Queued |
| `2` | Running |
| `3` | Succeeded |
| `4` | Failed |
| `5` | Cancelled |

### Risk Level

| 值 | 名称 |
| --- | --- |
| `1` | ReadOnly |
| `2` | Write |
| `3` | Destructive |
| `4` | ExternalNetwork |
| `5` | Shell |
| `6` | Admin |

### Provider Availability

| 值 | 名称 |
| --- | --- |
| `1` | Available |
| `2` | NeedsStart |
| `3` | Unavailable |

## 打包前兼容检查

插件打包前必须满足：

- `agentCapabilities` 能被规范化，不会被系统丢弃。
- 每个 capability 都有唯一 `id` 和 `tool.toolName`。
- 每个 capability 都声明合法 `domain`。
- 每个 capability 都声明 `catalog.operationKind`、`catalog.costClass`、
  `catalog.latencyClass`、`catalog.sideEffectLevel`。
- 每个 provider endpoint 路径合法，并能在安装后被系统路由到。
- 每个需要外部依赖的 capability 都有 `availabilityProbe`。
- 慢任务、高成本任务或外部网络任务默认支持异步或 sync-wait。
- 文件输入使用 `fileRef`，不使用宿主路径。
- 文件输出使用 artifact draft，不直接写用户文件区。
- 本地模拟器能通过 `tools/list` 和 `tools/call` 跑通。
- 发布包不包含 fixture、local broker config、mock server、真实 API key。

## 本地模拟器验证矩阵

至少验证：

| 场景 | 预期 |
| --- | --- |
| `GET /healthz` | 返回 `status=1` |
| `POST /v1/files/read` 读取 fixture | 成功返回 `dataBase64` |
| 缺少权限读取 fixture | 返回数字错误码 |
| `POST /v1/artifacts/create` | 返回 artifact draft |
| `GET /api/capabilities/-/runtime-access/{runtimeInstallId}` | 返回策略允许的能力 |
| MCP `tools/list` | 返回同一组能力 |
| MCP `tools/call` | 返回 `structuredContent` |
| provider unavailable | 返回稳定错误码或不可用状态 |
| async job | 返回 job，状态为数字枚举 |

通过以上矩阵后，插件打包进入 Nexus 系统时只需要正常安装和启动，不需要再为某个
runtime 写专用适配层。
