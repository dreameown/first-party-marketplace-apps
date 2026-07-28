# Smart Home MCP 调用文档

Smart Home Runtime 对 AI Agent 暴露一个 MCP endpoint，而不是把 Home Assistant
设备、实体或 Node-RED 流程分别注册成独立工具。工具数量保持稳定，设备和流程通过
参数查询与执行。

## Endpoint

应用商店能力声明：

```json
{
  "capabilityId": "smart-home-mcp",
  "transport": "unix_http",
  "socketPath": "/run/nas/smart-home/runtime.sock",
  "path": "/mcp"
}
```

## Provider discovery

AI 调用方不需要静态知道 Smart Home 的 providerId，也不需要枚举 Home Assistant
设备或 Node-RED 流程。推荐先通过应用商店 MCP 的 provider registry 精确发现能力：

```json
{
  "name": "listCapabilityProviders",
  "arguments": {
    "domain": "smart_home"
  }
}
```

也可以按具体意图过滤：

```json
{
  "name": "listCapabilityProviders",
  "arguments": {
    "capabilityIntent": "smart_home.control"
  }
}
```

Smart Home provider 会声明这些能力意图：

```json
{
  "domains": ["smart_home"],
  "capabilityIntents": [
    "smart_home.control",
    "smart_home.status",
    "smart_home.automation"
  ]
}
```

拿到 providerId 后：

1. `listCapabilityProviderTools` 列出该 provider 的固定工具集。
2. `callCapabilityProviderTool` 调用指定工具。

这层契约只负责“发现 provider、列工具、调工具”。是否选择 Smart Home、是否需要二次确认、
以及自然语言如何规划为工具调用，属于 AI 调用方策略，不在应用商店 MCP 内硬编码。

MCP 请求使用 JSON-RPC 2.0。当前支持：

- `tools/list`
- `tools/call`

## Tools

`tools/list` 返回固定工具集：

| Tool | 用途 |
| --- | --- |
| `nexusgen_ha_search_entities` | 搜索 Home Assistant 实体 |
| `nexusgen_ha_get_entity` | 获取单个实体状态 |
| `nexusgen_ha_call_service` | 调用 Home Assistant service |
| `nexusgen_nodered_list_workflows` | 列出显式发布给 AI 的 Node-RED 流程 |
| `nexusgen_nodered_run_workflow` | 执行一个显式发布的 Node-RED 流程 |

Home Assistant 上游 `ha-mcp` 的原始工具不会直接暴露给 Agent。Gateway 只把固定
NexusGen 工具映射到允许的上游调用，避免设备很多时 tool catalog 膨胀。

## 推荐调用顺序

1. 先调用 `nexusgen_ha_search_entities` 或
   `nexusgen_nodered_list_workflows` 找到可操作资源。
2. 如需确认状态，调用 `nexusgen_ha_get_entity`。
3. 执行动作时：
   - Home Assistant 设备控制使用 `nexusgen_ha_call_service`
   - Node-RED 自动化使用 `nexusgen_nodered_run_workflow`

## 示例：列出工具

请求：

```json
{
  "jsonrpc": "2.0",
  "id": "tools-1",
  "method": "tools/list"
}
```

响应会包含固定工具名。工具数量不随 HA 设备或 Node-RED 流程数量增长。

## 示例：搜索实体

请求：

```json
{
  "jsonrpc": "2.0",
  "id": "ha-search-1",
  "method": "tools/call",
  "params": {
    "name": "nexusgen_ha_search_entities",
    "arguments": {
      "query": "厨房",
      "domain": "light",
      "area": "kitchen",
      "limit": 20
    }
  }
}
```

参数：

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `query` | string | 否 | 名称、别名或关键词 |
| `domain` | string | 否 | HA domain，例如 `light`、`switch`、`climate` |
| `area` | string | 否 | 房间或区域 |
| `deviceClass` | string | 否 | 设备类别，Gateway 会映射为上游 `device_class` |
| `label` | string | 否 | 标签 |
| `limit` | integer | 否 | 返回上限，建议不超过 100 |

## 示例：获取实体状态

请求：

```json
{
  "jsonrpc": "2.0",
  "id": "ha-get-1",
  "method": "tools/call",
  "params": {
    "name": "nexusgen_ha_get_entity",
    "arguments": {
      "entityId": "light.kitchen_main"
    }
  }
}
```

Gateway 会映射到上游 `ha_get_state`：

```json
{
  "entity_id": "light.kitchen_main"
}
```

## 示例：调用 Home Assistant service

请求：

```json
{
  "jsonrpc": "2.0",
  "id": "ha-call-1",
  "method": "tools/call",
  "params": {
    "name": "nexusgen_ha_call_service",
    "arguments": {
      "domain": "light",
      "service": "turn_on",
      "target": {
        "entity_id": "light.kitchen_main"
      },
      "serviceData": {
        "brightness": 120
      }
    }
  }
}
```

Gateway 会映射到上游 `ha_call_service`，并把 `serviceData` 转成 HA 风格的
`service_data`：

```json
{
  "domain": "light",
  "service": "turn_on",
  "target": {
    "entity_id": "light.kitchen_main"
  },
  "service_data": {
    "brightness": 120
  }
}
```

## 示例：列出 Node-RED 流程

请求：

```json
{
  "jsonrpc": "2.0",
  "id": "nr-list-1",
  "method": "tools/call",
  "params": {
    "name": "nexusgen_nodered_list_workflows",
    "arguments": {}
  }
}
```

只会返回用户在 Node-RED 中显式发布给 AI 的流程。

## 示例：执行 Node-RED 流程

请求：

```json
{
  "jsonrpc": "2.0",
  "id": "nr-run-1",
  "method": "tools/call",
  "params": {
    "name": "nexusgen_nodered_run_workflow",
    "arguments": {
      "workflowId": "evening_mode",
      "input": {
        "room": "living_room"
      }
    }
  }
}
```

`input` 必须符合该流程发布时声明的 `inputSchema`。

## 错误处理

| 场景 | MCP error code | 说明 |
| --- | ---: | --- |
| 未知工具名 | `-32601` | 原始 HA 上游工具名不会被接受 |
| 参数缺失或格式错误 | `-32602` | 例如缺少 `entityId`、`domain` 或 `service` |
| HA MCP 不可用 | `-32603` | Home Assistant MCP 上游连接失败 |
| Node-RED registry 不可用 | `-32603` | 流程注册表不可用 |

## 设计约束

- 不把每个 HA 设备、实体、服务或 Node-RED 流程注册成独立 tool。
- 不把上游 ha-mcp 的 raw tool catalog 直接暴露给 AI。
- Agent 应通过搜索/列表拿到资源 ID，再调用固定执行工具。
- 高风险动作应在上层 Agent/应用权限系统中追加确认策略。
