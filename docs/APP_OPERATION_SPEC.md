# NexusGen 应用运维操作规范

> 本文档定义 NexusGen 第一方应用的运维操作标准，包括能力加载、运行时管理、监控告警等。
> 包含控件（Widget）保存到目标机目录后加载的完整操作流程。
>
> 同步自最新代码（2026-06-10）。

---

## 目录

- [一、运维架构概览](#一运维架构概览)
- [二、应用生命周期管理](#二应用生命周期管理)
- [三、能力加载操作规范](#三能力加载操作规范)
- [四、控件保存与加载规范](#四控件保存与加载规范)
- [五、运行时管理](#五运行时管理)
- [六、监控与告警](#六监控与告警)
- [七、故障处理](#七故障处理)
- [八、运维检查清单](#八运维检查清单)

---

## 一、运维架构概览

### 1.1 系统组件关系

```
┌─────────────────────────────────────────────────────────────────┐
│                      Center Services                            │
│   center-auth │ center-ca │ center-gateway │ center-app-store   │
└───────────────────────────────┬─────────────────────────────────┘
                                │ HTTPS
┌───────────────────────────────▼─────────────────────────────────┐
│                        NAS Device                                │
│  ┌─────────────────────────────────────────────────────────┐     │
│  │                  NexusGen Server                        │     │
│  │  ┌─────────────┐  ┌──────────────┐  ┌──────────────┐  │     │
│  │  │ Capability  │  │ Tool Catalog │  │  MCP Adapter │  │     │
│  │  │   Core      │  │              │  │              │  │     │
│  │  └──────┬──────┘  └──────────────┘  └──────────────┘  │     │
│  └─────────┼───────────────────────────────────────────────┘     │
│            │                                                       │
│  ┌─────────▼───────────────────────────────────────────────┐     │
│  │              Tool Provider Layer                         │     │
│  │  ┌─────────┐  ┌──────────┐  ┌────────────────────┐   │     │
│  │  │ Builtin │  │Docker App│  │   External MCP     │   │     │
│  │  └─────────┘  └──────────┘  └────────────────────┘   │     │
│  └───────────────────────────────────────────────────────┘     │
│                                                                  │
│  ┌─────────────────────────────────────────────────────────┐     │
│  │                 App Runtimes                            │     │
│  │  ┌──────────────┐  ┌──────────┐  ┌────────────────┐   │     │
│  │  │Hermes Agent  │  │ Jackett  │  │ SenseNova-U1   │   │     │
│  │  └──────────────┘  └──────────┘  └────────────────┘   │     │
│  └─────────────────────────────────────────────────────────┘     │
└─────────────────────────────────────────────────────────────────┘
```

### 1.2 标准目录结构

| 路径 | 用途 |
|------|------|
| `/opt/nas-stack/apps/` | 应用运行目录 |
| `/opt/nas-stack/app-installers/` | 安装器目录 |
| `/opt/nas-stack/app-data/` | 应用数据目录 |
| `/var/lib/nas/app-installers/` | 应用安装状态 |
| `/var/lib/nas/edge-proxy.d/` | 边缘代理配置 |

### 1.3 标准端口分配

| 应用 | 端口 | 用途 |
|------|------|------|
| NexusGen Server | 39080 | 主 API |
| Hermes Agent | 38643 | Agent API |
| Hermes Web | 38645 | Web UI |
| Jackett | 9117 | Jackett Web UI |

---

## 二、应用生命周期管理

### 2.1 安装流程

```bash
# 标准安装命令
/opt/nas-stack/apps/{app-id}/scripts/install-app.sh \
  --source-root /opt/nas-stack/app-installers/{app-id} \
  --install-root /opt/nas-stack/apps/{app-id}
```

**安装状态枚举**:

| 状态码 | 含义 | 说明 |
|--------|------|------|
| 1 | installing | 安装或升级中 |
| 2 | staged | 已安装，处于 staged/stopped |
| 3 | pending | 模型或外部资产待准备 |
| 4 | failed | 失败 |
| 5 | running | 运行中 |

### 2.2 升级流程

```bash
# 标准升级命令
/opt/nas-stack/apps/{app-id}/scripts/update-app.sh \
  --source-root /path/to/new-package \
  --install-root /opt/nas-stack/apps/{app-id}
```

**升级检查项**:
- [ ] 备份当前配置
- [ ] 验证新包 SHA256
- [ ] 执行 update script
- [ ] 验证服务启动
- [ ] 检查能力注册

### 2.3 卸载流程

```bash
# 标准卸载命令
/opt/nas-stack/apps/{app-id}/scripts/uninstall-app.sh \
  --install-root /opt/nas-stack/apps/{app-id}
```

**卸载检查项**:
- [ ] 停止服务
- [ ] 清理 systemd units
- [ ] 清理运行时数据（可选保留用户数据）
- [ ] 从能力注册表移除能力

### 2.4 启动/停止

```bash
# 启动应用
systemctl start nas-{app-id}-runtime.service

# 停止应用
systemctl stop nas-{app-id}-runtime.service

# 重启应用
systemctl restart nas-{app-id}-runtime.service

# 查看状态
systemctl status nas-{app-id}-runtime.service
```

---

## 三、能力加载操作规范

### 3.1 能力注册流程

```
应用安装
    │
    ▼
manifest 解析
    │
    ▼
能力注册表更新
    │
    ▼
Capability Core 感知
    │
    ▼
Tool Catalog 更新
    │
    ▼
Runtime 可发现
```

### 3.2 能力注册 API

**触发能力扫描**:

```bash
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/-/scan"
```

**验证能力注册**:

```bash
# 查看已注册能力
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities" | jq '.capabilities[] | select(.domain == "download")'
```

### 3.3 能力状态检查

```bash
#!/bin/bash
# check-capability-status.sh

CAPABILITY_ID="${1:-}"

if [[ -z "${CAPABILITY_ID}" ]]; then
  echo "Usage: $0 <capability-id>"
  exit 1
fi

response=$(curl -s -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/${CAPABILITY_ID}")

status=$(echo "$response" | jq -r '.availability // "unknown"')
provider=$(echo "$response" | jq -r '.provider_kind // "unknown"')

echo "Capability: ${CAPABILITY_ID}"
echo "Status: ${status}"
echo "Provider: ${provider}"

if [[ "$status" != "available" ]]; then
  echo "WARNING: Capability is not available"
  exit 1
fi
```

### 3.4 能力重载

```bash
# 重载所有能力
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/-/reload"

# 重载特定应用的能力
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/-/reload?appId=net.jackett"
```

---

## 四、控件保存与加载规范

### 4.1 控件概述

控件（Widget）是能力系统的 UI 展示层，可以在目标机上保存为配置文件，加载后自动渲染。

### 4.2 控件保存到目标机

#### 4.2.1 目标目录

```
/opt/nas-stack/apps/{app-id}/widgets/
```

#### 4.2.2 保存控件配置

```bash
# 1. 创建控件目录
sudo mkdir -p /opt/nas-stack/apps/net.jackett/widgets

# 2. 创建控件配置文件
sudo tee /opt/nas-stack/apps/net.jackett/widgets/bt-search-card.json > /dev/null << 'EOF'
{
  "id": "bt-search-card-v1",
  "name": "BT 搜索控件",
  "version": "1.0.0",
  "type": "capability-card",
  "capabilityId": "jackett-search",
  "config": {
    "displayMode": "compact",
    "defaultLimit": 10,
    "showIndexers": true,
    "autoRefresh": false
  },
  "layout": {
    "width": 320,
    "height": 240,
    "position": "top"
  },
  "theme": {
    "primary": "#4A90D9",
    "background": "#ffffff"
  }
}
EOF

# 3. 设置文件权限
sudo chmod 644 /opt/nas-stack/apps/net.jackett/widgets/bt-search-card.json

# 4. 验证保存
ls -la /opt/nas-stack/apps/net.jackett/widgets/
```

#### 4.2.3 控件配置字段说明

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `id` | string | 是 | 控件唯一标识 |
| `name` | string | 是 | 控件显示名称 |
| `version` | string | 是 | 控件版本 |
| `type` | enum | 是 | `capability-card`/`result-list`/`form` |
| `capabilityId` | string | 是 | 关联的能力 ID |
| `config.displayMode` | string | 否 | `compact`/`full`/`preview` |
| `config.defaultLimit` | number | 否 | 默认结果数量 |
| `layout.width` | number | 否 | 控件宽度 |
| `layout.height` | number | 否 | 控件高度 |

### 4.3 加载控件

#### 4.3.1 自动加载

控件在以下时机自动加载：

1. **应用启动时**: 系统扫描 `{appRoot}/widgets/` 目录
2. **能力刷新时**: 调用能力重载 API
3. **配置变更时**: widgets 目录有文件变更

#### 4.3.2 手动刷新控件

```bash
# 通过 API 刷新控件
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/net.jackett/widgets/refresh"

# 验证控件加载
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/net.jackett/widgets" | jq '.'
```

**预期响应**:

```json
{
  "appId": "net.jackett",
  "widgets": [
    {
      "id": "bt-search-card-v1",
      "name": "BT 搜索控件",
      "version": "1.0.0",
      "loadedAt": "2026-06-10T12:00:00Z",
      "status": "active"
    }
  ],
  "total": 1
}
```

### 4.4 控件生命周期管理

#### 4.4.1 启用控件

```bash
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/net.jackett/widgets/bt-search-card-v1/enable"
```

#### 4.4.2 禁用控件

```bash
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/net.jackett/widgets/bt-search-card-v1/disable"
```

#### 4.4.3 删除控件

```bash
# 删除控件配置文件
sudo rm /opt/nas-stack/apps/net.jackett/widgets/bt-search-card-v1.json

# 刷新控件列表
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/net.jackett/widgets/refresh"
```

### 4.5 控件渲染验证

```bash
# 获取控件渲染配置
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/apps/net.jackett/widgets/bt-search-card-v1/render" | jq '.'
```

**预期响应**:

```json
{
  "widgetId": "bt-search-card-v1",
  "capabilityId": "jackett-search",
  "renderContext": {
    "userId": "user-001",
    "sessionId": "session-xxx",
    "locale": "zh-CN"
  },
  "inputSchema": {
    "query": {"type": "string"},
    "limit": {"type": "integer", "default": 10},
    "indexer": {"type": "string"}
  },
  "outputSchema": {
    "results": {"type": "array"},
    "total": {"type": "integer"}
  }
}
```

---

## 五、运行时管理

### 5.1 Hermes Agent Runtime

#### 5.1.1 服务管理

```bash
# 查看服务状态
systemctl status nas-hermes-agent-runtime.service

# 查看运行时日志
journalctl -u nas-hermes-agent-runtime -f

# 进入容器
docker exec -it nas-hermes-agent-runtime bash
```

#### 5.1.2 工作区管理

```bash
# 查看工作区
ls -la /opt/data/workspace/agent/hermes-runtime/workspace/

# 清理工作区
rm -rf /opt/data/workspace/agent/hermes-runtime/workspace/*
```

#### 5.1.3 能力调用测试

```bash
# 通过 MCP 调用
curl -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 1,
    "method": "tools/call",
    "params": {
      "name": "jackettSearch",
      "arguments": {"query": "ubuntu 22.04", "limit": 5}
    }
  }' \
  "http://localhost:39080/api/mcp/agent.hermes-runtime"
```

### 5.2 Jackett Runtime

#### 5.2.1 服务管理

```bash
# 查看服务状态
systemctl status nas-jackett-runtime.service

# 查看 Jackett 状态
curl -s "http://localhost:9117/api/v2.0/health" | jq '.'

# 查看适配器日志
journalctl -u nas-jackett-runtime -f
```

#### 5.2.2 Socket 验证

```bash
# 验证 Unix Socket 存在
ls -la /run/nas/jackett/runtime.sock

# 测试 Socket 连接
curl -s --unix-socket /run/nas/jackett/runtime.sock \
  "http://localhost/v1/status" | jq '.'
```

### 5.3 通用运行时命令

```bash
# 查看所有 NAS 应用状态
systemctl list-units 'nas-*.service' --no-pager

# 查看应用进程
ps aux | grep -E 'hermes|jackett|sensenova' | grep -v grep

# 查看资源使用
docker stats --no-stream
```

---

## 六、监控与告警

### 6.1 关键指标

| 指标 | 阈值 | 说明 |
|------|------|------|
| API 响应时间 | > 2s | 告警 |
| 能力调用失败率 | > 5% | 告警 |
| 队列深度 | > 100 | 警告 |
| 容器 CPU | > 80% | 警告 |
| 容器内存 | > 90% | 告警 |
| 磁盘使用 | > 85% | 警告 |

### 6.2 监控 API

```bash
# 队列状态
curl -H "Authorization: Bearer ${TOKEN}" \
  "http://localhost:39080/api/capabilities/-/queue/status" | jq '.'
```

**响应示例**:

```json
{
  "global": {
    "queued": 5,
    "running": 2,
    "maxQueued": 500,
    "maxRunning": 4
  },
  "byProvider": {
    "net.jackett": {"queued": 1, "running": 1}
  },
  "byUser": {
    "user-001": {"queued": 2, "running": 1}
  }
}
```

### 6.3 健康检查

```bash
#!/bin/bash
# health-check.sh

TOKEN="${NEXUSGEN_TOKEN:-}"
BASE_URL="${NEXUSGEN_API_BASE:-http://localhost:39080}"

check_api() {
  local endpoint="$1"
  local timeout="${2:-5}"
  
  if curl -sf -m "$timeout" -H "Authorization: Bearer ${TOKEN}" \
    "${BASE_URL}${endpoint}" > /dev/null 2>&1; then
    echo "[OK] ${endpoint}"
    return 0
  else
    echo "[FAIL] ${endpoint}"
    return 1
  fi
}

echo "=== NexusGen Health Check ==="
echo "Time: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
echo ""

failures=0

# API 健康检查
check_api "/api/health" || ((failures++))
check_api "/api/capabilities" || ((failures++))
check_api "/api/capabilities/-/queue/status" || ((failures++))
check_api "/api/mcp/agent.hermes-runtime" || ((failures++))

# Docker 服务检查
docker ps --filter "name=nas-" --format "{{.Names}}\t{{.Status}}" | while read -r name status; do
  if echo "$status" | grep -q "Up"; then
    echo "[OK] ${name} is ${status}"
  else
    echo "[WARN] ${name} is ${status}"
    ((failures++))
  fi
done

echo ""
echo "Failed checks: ${failures}"
exit $((failures > 0 ? 1 : 0))
```

---

## 七、故障处理

### 7.1 常见故障与处理

| 故障现象 | 可能原因 | 处理步骤 |
|----------|----------|----------|
| 能力不可用 | 应用未启动 | 启动应用服务 |
| | 能力注册失败 | 检查 manifest 格式 |
| | Provider 不可用 | 检查容器状态 |
| MCP 调用超时 | 服务过载 | 检查队列状态 |
| | 网络问题 | 检查容器网络 |
| 控件不显示 | 配置文件错误 | 检查 JSON 格式 |
| | 权限不足 | 检查文件权限 |
| | 未刷新 | 调用刷新 API |

### 7.2 日志分析

```bash
# 查看最近错误日志
journalctl -u nas-backend -p err --since "1 hour ago" | tail -50

# 搜索能力相关日志
journalctl -u nas-backend | grep -i "capability\|tool\|mcp" | tail -100

# 查看容器日志
docker logs nas-hermes-agent-runtime --tail 100 --since "10m"
```

### 7.3 能力恢复流程

```bash
#!/bin/bash
# recover-capability.sh

APP_ID="${1:-}"

if [[ -z "${APP_ID}" ]]; then
  echo "Usage: $0 <app-id>"
  exit 1
fi

echo "=== Recovering capability for ${APP_ID} ==="

# 1. 重启应用
echo "[1/5] Restarting application..."
systemctl restart "nas-${APP_ID}-runtime.service" 2>/dev/null || true
sleep 5

# 2. 等待服务就绪
echo "[2/5] Waiting for service..."
sleep 10

# 3. 刷新能力注册
echo "[3/5] Reloading capabilities..."
curl -s -X POST \
  -H "Authorization: Bearer ${TOKEN:-}" \
  "http://localhost:39080/api/capabilities/-/reload?appId=${APP_ID}"

# 4. 验证能力
echo "[4/5] Verifying capabilities..."
curl -s -H "Authorization: Bearer ${TOKEN:-}" \
  "http://localhost:39080/api/capabilities" | jq '.capabilities | length'

# 5. 刷新控件
echo "[5/5] Refreshing widgets..."
curl -s -X POST \
  -H "Authorization: Bearer ${TOKEN:-}" \
  "http://localhost:39080/api/apps/${APP_ID}/widgets/refresh"

echo "=== Recovery complete ==="
```

---

## 八、运维检查清单

### 8.1 日常检查

- [ ] 所有应用服务状态正常
- [ ] 能力注册完整
- [ ] 队列状态正常
- [ ] 磁盘空间充足
- [ ] 日志无异常错误

### 8.2 周检检查

- [ ] 应用版本与 manifest 一致
- [ ] 控件配置完整
- [ ] 备份策略执行
- [ ] 证书有效期
- [ ] 安全补丁更新

### 8.3 月检检查

- [ ] 性能趋势分析
- [ ] 容量规划评估
- [ ] 文档更新
- [ ] 灾备演练
- [ ] 依赖更新

---

## 相关文档

- [能力开发文档](./CAPABILITY_APP_DEVELOPMENT.md) - 能力系统详细说明
- [测试规范](./APP_CAPABILITY_TESTING.md) - 测试流程和验证
- [打包指南](./APP_PACKAGING_GUIDE.md) - 打包模式和发布
- [架构文档](./CAPABILITY_SYSTEM_ARCHITECTURE.md) - 分层架构
- [环境契约](./APP_ENVIRONMENT_CONTRACT.md) - 环境配置规范
