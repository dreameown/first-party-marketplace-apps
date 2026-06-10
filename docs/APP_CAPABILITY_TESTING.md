# NexusGen 应用能力测试规范

> 本文档定义应用开发部门测试 NexusGen 能力暴露系统的标准流程与规范。
> 包含能力发现验证、运行时能力加载、以及控件（widget）保存与加载的完整测试方案。
>
> 同步自最新代码（2026-06-10）。

---

## 目录

- [一、测试环境配置](#一测试环境配置)
- [二、能力发现 API 测试](#二能力发现-api-测试)
- [三、Runtime Access 测试](#三runtime-access-测试)
- [四、MCP 适配协议测试](#四mcp-适配协议测试)
- [五、能力调用测试矩阵](#五能力调用测试矩阵)
- [六、控件（Widget）保存与加载规范](#六控件widget-保存与加载规范)
- [七、测试检查清单](#七测试检查清单)
- [附录：测试 fixture 示例](#附录测试-fixture-示例)

---

## 一、测试环境配置

### 1.1 环境类型

| 环境 | 用途 | 数据来源 | 认证 |
|------|------|----------|------|
| local simulator | 开发者本机自动化测试 | fixture、临时 artifact | 模拟用户上下文 |
| device staging | NAS 设备联调测试 | NexusGen staging API | 真实用户 token |
| release production | 正式发布前验收 | NexusGen production API | 真实用户授权 |

### 1.2 测试配置示例

创建测试配置 `test/config/app-test-broker.json`：

```json
{
  "schemaVersion": 1,
  "mode": 2,
  "appId": "test.app",
  "user": {
    "userId": "test-user-001",
    "role": 1,
    "permissions": [
      "file_read",
      "file_write",
      "file_delete",
      "app_tool_call",
      "network_request"
    ]
  },
  "broker": {
    "baseUrl": "http://127.0.0.1:39080",
    "token": "test-token-replace-in-ci"
  },
  "fixtures": {
    "fileRoot": "./test/fixtures/files",
    "artifactRoot": "./test/fixtures/artifacts"
  }
}
```

### 1.3 测试启动命令

```bash
# 本地 simulator 测试
npm run test:local

# Device staging 测试（需要 NAS 设备）
npm run test:staging -- --device=192.168.1.100

# Production 验收测试
npm run test:production
```

---

## 二、能力发现 API 测试

### 2.1 列出当前用户可发现的能力

**API**: `GET /api/capabilities`

**测试用例**:

```bash
# 获取用户可发现的能力列表
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities" | jq '.'
```

**预期响应**:

```json
{
  "capabilities": [
    {
      "id": "searchLibrary",
      "domain": "library",
      "label": "搜索资料库",
      "exposure": { "userApi": true }
    },
    {
      "id": "jackett-search",
      "domain": "download",
      "label": "搜索 BT 资源",
      "exposure": { "userApi": true }
    }
  ],
  "total": 15
}
```

### 2.2 获取能力详情

**API**: `GET /api/capabilities/{capabilityId}`

**测试用例**:

```bash
# 获取 jackett-search 能力详情
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/jackett-search" | jq '.'
```

**预期响应**:

```json
{
  "id": "jackett-search",
  "name": "Search torrents",
  "domain": "download",
  "capabilityIntent": "torrent.search",
  "catalog": {
    "operationKind": 1,
    "costClass": 2,
    "latencyClass": 2,
    "sideEffectLevel": 5
  },
  "tool": {
    "componentId": "net.jackett",
    "socketPath": "/run/nas/jackett/runtime.sock"
  }
}
```

---

## 三、Runtime Access 测试

### 3.1 列出 runtime 可访问的能力

**API**: `GET /api/capabilities/-/runtime-access/{runtimeId}`

**测试用例**:

```bash
# 获取 Hermes runtime 可访问的能力
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/-/runtime-access/agent.hermes-runtime" | jq '.'
```

**预期响应**:

```json
{
  "runtimeId": "agent.hermes-runtime",
  "capabilities": [
    {
      "id": "jackett-search",
      "toolName": "jackettSearch",
      "allowedIntents": ["torrent.search"]
    }
  ],
  "policy": {
    "maxRiskLevel": 4,
    "deniedToolNames": ["writeLocalFile", "executeShellCommand"]
  }
}
```

### 3.2 调用 runtime 可访问的能力

**API**: `POST /api/capabilities/-/runtime-access/{runtimeId}/{capabilityId}/invoke`

**测试用例**:

```bash
# 通过 Hermes runtime 调用 jackett-search
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"arguments": {"query": "ubuntu 22.04"}, "mode": 1}' \
  "http://localhost:39080/api/capabilities/-/runtime-access/agent.hermes-runtime/jackett-search/invoke" | jq '.'
```

---

## 四、MCP 适配协议测试

### 4.1 MCP Endpoint

```
POST /api/mcp/{runtimeId}
```

**协议版本**: `2025-03-26`

### 4.2 initialize

```bash
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 1,
    "method": "initialize",
    "params": {
      "protocolVersion": "2025-03-26",
      "clientInfo": {"name": "test-client", "version": "1.0.0"}
    }
  }' \
  "http://localhost:39080/api/mcp/agent.hermes-runtime"
```

### 4.3 tools/list

```bash
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 2,
    "method": "tools/list",
    "params": {}
  }' \
  "http://localhost:39080/api/mcp/agent.hermes-runtime"
```

**预期响应**:

```json
{
  "jsonrpc": "2.0",
  "id": 2,
  "result": {
    "tools": [
      {
        "name": "jackettSearch",
        "description": "通过本地 Jackett 运行时搜索 BT 资源",
        "inputSchema": {
          "type": "object",
          "properties": {
            "query": {"type": "string"},
            "limit": {"type": "integer"},
            "indexer": {"type": "string"}
          },
          "required": ["query"]
        }
      }
    ]
  }
}
```

### 4.4 tools/call

```bash
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 3,
    "method": "tools/call",
    "params": {
      "name": "jackettSearch",
      "arguments": {"query": "ubuntu 22.04", "limit": 10}
    }
  }' \
  "http://localhost:39080/api/mcp/agent.hermes-runtime"
```

---

## 五、能力调用测试矩阵

### 5.1 同步调用测试

| 能力 ID | 输入参数 | 预期结果 | 超时 |
|---------|----------|----------|------|
| `searchLibrary` | `{"query": "风景", "type": "image"}` | 返回匹配文件列表 | 30s |
| `createTodo` | `{"title": "测试待办", "priority": 1}` | 创建成功，返回 todo ID | 10s |
| `jackett-search` | `{"query": "ubuntu 22.04"}` | 返回 BT 资源列表 | 30s |

### 5.2 异步调用测试

| 能力 ID | 输入参数 | 预期行为 |
|---------|----------|----------|
| `generatePdf` | `{"content": "测试内容"}` | 返回 job ID，状态 `queued` |
| `generateImage` | `{"prompt": "a cat"}` | 返回 job ID，状态 `queued` |
| `createDownloadJob` | `{"url": "http://example.com/file.zip"}` | 返回 job ID，状态 `queued` |

**异步 Job 查询**:

```bash
# 查询 job 状态
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/-/jobs/{jobId}" | jq '.'
```

**Job 状态枚举**:
- `1`: queued（排队中）
- `2`: running（执行中）
- `3`: succeeded（成功）
- `4`: failed（失败）
- `5`: cancelled（取消）

### 5.3 错误场景测试

| 场景 | 预期错误码 | 预期消息 |
|------|-----------|----------|
| 无权限调用 | `403` | 权限不足 |
| 能力不存在 | `404` | 能力未找到 |
| 参数缺失 | `400` | 缺少必填参数 |
| 队列已满 | `429` | 队列已满，请稍后重试 |
| 执行超时 | `504` | 执行超时 |

---

## 六、控件（Widget）保存与加载规范

### 6.1 控件保存流程

当用户在测试过程中需要保存控件配置到目标机时，按以下流程操作：

#### 6.1.1 保存控件到目标机目录

**目标目录**: `/opt/nas-stack/apps/{app-id}/widgets/`

**操作步骤**:

1. 确认目标应用已安装并处于运行状态
2. 创建控件配置文件：

```bash
# 在 NAS 设备上执行
sudo mkdir -p /opt/nas-stack/apps/your-app/widgets
sudo tee /opt/nas-stack/apps/your-app/widgets/my-widget.json > /dev/null << 'EOF'
{
  "id": "my-widget-001",
  "name": "我的测试控件",
  "version": "1.0.0",
  "type": "capability-card",
  "config": {
    "capabilityId": "jackett-search",
    "displayMode": "compact",
    "autoRefresh": false
  },
  "layout": {
    "width": 300,
    "height": 200
  }
}
EOF
sudo chmod 644 /opt/nas-stack/apps/your-app/widgets/my-widget.json
```

#### 6.1.2 控件配置字段说明

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `id` | string | 是 | 控件唯一标识 |
| `name` | string | 是 | 控件显示名称 |
| `version` | string | 是 | 控件版本号 |
| `type` | string | 是 | 控件类型（`capability-card`、`result-list`、`form`） |
| `config.capabilityId` | string | 是 | 关联的能力 ID |
| `config.displayMode` | string | 否 | 显示模式（`compact`、`full`、`preview`） |
| `config.autoRefresh` | boolean | 否 | 是否自动刷新 |
| `layout.width` | number | 否 | 控件宽度（像素） |
| `layout.height` | number | 否 | 控件高度（像素） |

### 6.2 加载控件规范

#### 6.2.1 控件加载时机

控件在以下时机自动加载：

1. **应用启动时**: 系统扫描 `{appRoot}/widgets/` 目录，加载所有控件
2. **运行时更新**: 当 `widgets/` 目录有变更时，触发热加载
3. **手动刷新**: 调用管理 API 强制刷新控件列表

#### 6.2.2 控件加载 API

**获取应用控件列表**:

```bash
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/{appId}/widgets" | jq '.'
```

**预期响应**:

```json
{
  "appId": "net.jackett",
  "widgets": [
    {
      "id": "my-widget-001",
      "name": "我的测试控件",
      "version": "1.0.0",
      "loadedAt": "2026-06-10T10:00:00Z",
      "status": "active"
    }
  ]
}
```

**刷新控件列表**:

```bash
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/{appId}/widgets/refresh" | jq '.'
```

#### 6.2.3 控件渲染配置

控件渲染时，系统会注入以下上下文：

```json
{
  "widgetContext": {
    "userId": "user-001",
    "sessionId": "session-xxx",
    "capabilityId": "jackett-search",
    "runtimeId": "agent.hermes-runtime",
    "locale": "zh-CN",
    "theme": "light"
  },
  "capabilityConfig": {
    "defaultLimit": 10,
    "maxLimit": 50,
    "allowedFilters": ["query", "indexer"]
  }
}
```

### 6.3 控件测试验证

#### 6.3.1 验证控件文件存在

```bash
# 在 NAS 设备上验证
ls -la /opt/nas-stack/apps/net.jackett/widgets/
```

#### 6.3.2 验证控件加载成功

```bash
# 检查应用日志
journalctl -u nas-jackett-runtime -n 50 | grep -i widget
```

**预期日志**:

```
[INFO] Widget loader: Found 1 widget(s) in /opt/nas-stack/apps/net.jackett/widgets/
[INFO] Widget loader: Loaded widget 'my-widget-001'
[INFO] Widget loader: All widgets initialized successfully
```

#### 6.3.3 验证控件 API 可访问

```bash
# 通过 API 获取控件
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/net.jackett/widgets/my-widget-001" | jq '.'
```

**预期响应**:

```json
{
  "id": "my-widget-001",
  "name": "我的测试控件",
  "status": "active",
  "loadedAt": "2026-06-10T10:00:00Z"
}
```

---

## 七、测试检查清单

### 7.1 能力发现测试

- [ ] `GET /api/capabilities` 返回所有已安装应用的能力
- [ ] `GET /api/capabilities/{id}` 返回正确的能力详情
- [ ] 能力列表按 domain 正确分类
- [ ] 已禁用的能力不在列表中

### 7.2 Runtime Access 测试

- [ ] Hermes runtime 可访问 `jackett-search` 能力
- [ ] Runtime 只能访问 `runtimeToolAccess` 策略允许的能力
- [ ] `deniedToolNames` 中的工具不可调用
- [ ] `maxRiskLevel` 限制生效

### 7.3 MCP 协议测试

- [ ] `initialize` 返回正确的协议版本
- [ ] `ping` 返回 `pong`
- [ ] `tools/list` 返回过滤后的工具列表
- [ ] `tools/call` 正确调用能力并返回结果
- [ ] 错误响应使用 MCP 格式

### 7.4 能力调用测试

- [ ] 同步调用立即返回结果
- [ ] 异步调用返回 job ID
- [ ] Job 状态转换正确（queued → running → succeeded）
- [ ] 错误场景返回正确的错误码
- [ ] 队列满时返回 429

### 7.5 控件保存与加载测试

- [ ] 控件文件可保存到目标目录
- [ ] 控件在应用启动时自动加载
- [ ] 控件配置格式正确验证通过
- [ ] 控件 API 可返回加载状态
- [ ] 控件热更新生效

---

## 附录：测试 fixture 示例

### A.1 测试用图片文件

创建 `test/fixtures/files/test-image.jpg`：

```bash
# 使用测试图片
cp /path/to/sample.jpg test/fixtures/files/test-image.jpg
```

### A.2 测试用 artifact

创建 `test/fixtures/artifacts/output.pdf` 用于测试 artifact 上传功能。

### A.3 测试环境变量

```bash
# .env.test
NEXUSGEN_API_BASE=http://localhost:39080
NEXUSGEN_TEST_TOKEN=test-token-xxx
NEXUSGEN_TEST_USER_ID=test-user-001
RUNTIME_ID=agent.hermes-runtime
```

---

## 相关文档

- [能力开发文档](./CAPABILITY_APP_DEVELOPMENT.md) - 完整的能力系统说明
- [架构文档](./CAPABILITY_SYSTEM_ARCHITECTURE.md) - 能力分层架构
- [环境契约](./APP_ENVIRONMENT_CONTRACT.md) - 环境配置规范
- [打包指南](./APP_PACKAGING_GUIDE.md) - 应用打包与部署
- [操作规范](./APP_OPERATION_SPEC.md) - 运维操作标准
