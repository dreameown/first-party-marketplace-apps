# AI Model Call Path

本文档说明 Marketplace 应用、Agent runtime 与 AI system 之间的模型调用路径。
目标是避免把模型地址、模型名称和上游 API key 分散写到应用代码里。

## 总览

```text
Agent runtime or platform server
  -> OpenAI-compatible API
  -> AI Gateway
  -> routing.json task_model
  -> ai-system worker
  -> AI_UPSTREAM_* base URL
  -> local runtime or remote provider
```

Agent runtime 安装为市场应用时，容器内路径通常是：

```text
Agent runtime
  -> OPENAI_BASE_URL=http://ai-gateway-proxy:8644/v1
  -> ai-gateway-proxy
  -> gateway socket or HTTP gateway
  -> ai-system gateway
```

本地单机开发时，如果不安装主体系统，可以把 `OPENAI_BASE_URL` 指向一个
OpenAI-compatible 本地或远程模型服务。平台能力工具仍通过
`LOCAL_APP_SIMULATOR.md` 中的 local App Broker/MCP endpoint 暴露。

## 配置归属

| 配置 | 归属 | 说明 |
| --- | --- | --- |
| `MODEL_ID` | Agent runtime | Runtime 传给 OpenAI-compatible API 的模型名 |
| `OPENAI_BASE_URL` / `OPENAI_API_BASE_URL` | Agent runtime | runtime 访问模型 API 的入口 |
| `OPENAI_API_KEY` | Agent runtime | 只用于访问该入口，不应成为能力权限开关 |
| `AI_ROUTING_CONFIG` | ai-system gateway | 指向 `routing.json` |
| `routing.json -> task_model` | ai-system router | 按 chat/embed/vision/rerank 选择服务端模型 |
| `AI_UPSTREAM_CHAT_BASE_URL` | ai-system worker | chat/vision 默认上游 |
| `AI_UPSTREAM_EMBED_*_BASE_URL` | ai-system worker | embedding 上游 |
| `AI_UPSTREAM_*_API_KEY` | ai-system worker | 上游 provider 鉴权 |
| `AI_LLM_MODEL_DIR` / `AI_LLM_GGUF_PATH` | local model runtime | 本地 GGUF 模型位置 |
| `AI_LLM_SERVED_MODEL_NAME` | local model runtime | 本地 LLM 对外暴露的模型名 |
| `AI_EMBED_MODEL_PATH` / `AI_EMBED_MODEL_NAME` | local embedding runtime | 本地 embedding 模型位置和服务名 |

## 服务端路由规则

`ai-system` 的 router 读取 `AI_ROUTING_CONFIG` 指向的 JSON 文件：

```json
{
  "default_accel": "gpu",
  "task_accel": {
    "chat": "gpu",
    "embed": "cpu",
    "vision": "gpu"
  },
  "task_model": {
    "chat": "local-chat-model",
    "embed": "local-embed-model",
    "vision": "local-chat-model"
  }
}
```

正常路径下，客户端请求中的 `model` 不决定最终模型。服务端按 task type 选择
`task_model`。只有显式开启 `AI_ALLOW_CLIENT_MODEL` 时，客户端模型名才允许覆盖
服务端路由；该开关不应用作默认开发方案。

## 本地模型一致性

本地 llama.cpp / Infinity runtime 必须保证三个名字一致：

| 类型 | 位置 |
| --- | --- |
| LLM routing name | `routing.json -> task_model.chat` |
| LLM served name | `AI_LLM_SERVED_MODEL_NAME` |
| LLM artifact | `AI_LLM_MODEL_DIR` 或 `AI_LLM_GGUF_PATH` |

推荐：

```text
AI_LLM_MODEL_DIR=/models/example/chat
AI_LLM_SERVED_MODEL_NAME=local-chat-model
routing.json task_model.chat=local-chat-model
```

Embedding 同理：

```text
AI_EMBED_MODEL_PATH=/models/example/embed
AI_EMBED_MODEL_NAME=local-embed-model
routing.json task_model.embed=local-embed-model
```

## Agent Runtime 与 AI Gateway

Agent runtime 的市场应用 compose 中，模型入口由这些变量控制：

```text
MODEL_ID
OPENAI_BASE_URL
OPENAI_API_BASE_URL
OPENAI_API_KEY
```

生产默认值应指向受控 AI Gateway proxy：

```text
OPENAI_BASE_URL=http://ai-gateway-proxy:8644/v1
```

这条路径只负责模型推理。runtime 调用平台文件、artifact、应用能力时，
应走 runtime access/MCP：

```text
/api/capabilities/-/runtime-access/{runtimeInstallId}
/api/mcp/{runtimeInstallId}
```

不要把能力工具写进 runtime 本地插件，也不要让 runtime 直接访问宿主文件系统。

## 单机开发组合

不安装主体系统时，推荐启动两个边界：

```text
1. OpenAI-compatible model endpoint
   例如本地 llama.cpp、远程兼容 API、或团队统一模型网关。

2. Local App Broker simulator
   提供 fileRef、artifact draft、capability、MCP runtime access。
```

Agent runtime 的开发配置示例：

```text
OPENAI_BASE_URL=http://127.0.0.1:8000/v1
MODEL_ID=dev-chat-model
MCP_ENDPOINT=http://127.0.0.1:39080/api/mcp/runtime.example
```

模型调用和能力调用必须分开配置。模型 endpoint 不承担文件权限、artifact 保存、
能力队列或工具审计。

## Secret 约束

真实 API key 不得提交到仓库。开发配置只能提交 `.example` 模板或占位符：

```text
AI_UPSTREAM_CHAT_API_KEY=
AI_UPSTREAM_EMBED_CPU_API_KEY=
OPENAI_API_KEY=
```

如果某个 remote-dev 文件已经包含真实 key，必须轮换 key，并把文件改成
不含 secret 的示例配置。
