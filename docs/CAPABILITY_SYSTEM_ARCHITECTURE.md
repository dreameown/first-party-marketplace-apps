# Capability System Architecture

本文档定义 NexusGen 能力体系的分层边界。应用、Agent runtime、LLM tool
catalog 和底层 provider 都必须按这个边界接入，避免能力被写死到某个 runtime
或绕过中心队列治理。

## Layers

```text
App Marketplace
  安装、发布、包校验、manifest 收敛

Capability Core
  能力注册、暴露策略、权限、队列、审计、状态、统一调用入口

Tool Provider Layer
  Builtin、Docker App、External MCP、Internal MCP 的底层执行适配

Agent Tool Catalog
  面向 LLM 的 tool schema、描述压缩、catalog 检索、意图规划

Runtime Access Layer
  Local Agent、Hermes、其他 runtime 根据策略动态发现和调用能力
```

## Ownership

`Capability Core` 是系统能力的最高入口。所有用户态 Agent、runtime、外部 API
和应用间调用都必须进入 Capability Core，再由 Capability Core 决定同步执行或
进入队列。

`Tool Provider Layer` 只描述能力来自哪里以及如何执行。它不能成为用户 API 或
runtime 的直接入口。

`Agent Tool Catalog` 只负责让 LLM 知道“当前可以调用什么”。LLM 看到的是
tools，系统治理的是 capabilities。

`App Marketplace` 只负责声明和安装能力。生产者应用不能写 `hermes-agent`、
`local-agent` 这类消费者目标。

`Runtime Access Layer` 只声明访问策略，例如 allowed domains、denied permissions
和 max risk level。runtime 不应直接访问其他应用 socket。

## Registry Fields

Capability registry 必须保留足够的治理信息：

- `id`: 对外能力 ID，当前与 tool name 对齐。
- `domain`: 通用能力域，例如 `generation`、`file`、`media`。
- `catalog_json`: 操作类型、成本、延迟、副作用、输出类型。
- `provider_kind` / `provider_id` / `provider_key`: provider 来源。
- `capability_key`: 队列治理使用的能力 key。
- `availability`: provider 当前可用状态。
- `risk_level`: 能力风险等级。
- `execution_mode`: 默认同步或异步。
- `queue_policy_json`: 能力队列策略快照。
- `required_permissions_json`: 调用所需权限。
- `exposure_*`: AI tools、用户 API、内部 API、公开 API 暴露策略。

## Runtime Discovery

Runtime 使用 mediated access API 动态发现能力：

```http
GET /api/capabilities/-/runtime-access/{runtimeInstallId}
POST /api/capabilities/-/runtime-access/{runtimeInstallId}/{capabilityId}/invoke
```

该 API 每次按当前 registry 和 runtime policy 计算结果。先安装 runtime、后安装能力
应用时，不需要重新安装 runtime。

标准 MCP runtime 使用同一套内核能力，通过薄 MCP Adapter 暴露：

```http
POST /api/mcp/{runtimeInstallId}
```

MCP Adapter 只做 JSON-RPC/MCP 工具协议转换：

- `tools/list` -> runtime access capability list
- `tools/call` -> runtime access invoke
- tool result -> MCP `content` + `structuredContent`

权限、审计、队列、artifact、filegateway 仍由能力内核处理。

## Execution

统一调用链：

```text
Caller
  -> Capability Core
  -> permission / exposure / queue policy
  -> Tool Provider Adapter
  -> app runtime / builtin / MCP
  -> result or artifact draft
```

高成本、高延迟或高风险能力必须由 Capability Core 入队治理。底层 provider 可以有
自己的内部 task queue，但它不能替代中心队列。
