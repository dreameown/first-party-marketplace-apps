# NexusGen 能力暴露文档

> 应用开发部门能力接入协议。同步自 `nexusgen1-rescue-clean` 最新代码（2026-06-10）。
>
> 旧文档已标记为过时，差异见本文档末尾附录。

---

## 目录

- [一、整体架构](#一整体架构)
- [二、能力分层体系](#二能力分层体系)
- [三、工具注册与清单](#三工具注册与清单)
- [四、Tool Manifest 协议](#四tool-manifest-协议)
- [五、Capability Core API](#五capability-core-api)
- [六、MCP 适配协议](#六mcp-适配协议)
- [七、Agent Skill 系统](#七agent-skill-系统)
- [八、Agent Workflow 系统](#八agent-workflow-系统)
- [九、Prompt Task Frame 语义层](#九prompt-task-frame-语义层)
- [十、Tool Result 与 Artifact 交付](#十tool-result-与-artifact-交付)
- [十一、环境契约](#十一环境契约)
- [十二、开发检查清单](#十二开发检查清单)
- [附录：旧文档差异对照](#附录旧文档差异对照)

---

## 一、整体架构

```
┌─────────────────────────────────────────────────────────────────┐
│                     App Marketplace                          │
│         安装、发布、包校验、manifest 收敛                     │
└──────────────────────┬──────────────────────────────────────┘
                       │ agentCapabilities in app-store.json
┌──────────────────────▼──────────────────────────────────────┐
│                   Capability Core                            │
│   能力注册 · 暴露策略 · 权限 · 队列 · 审计 · 统一调用入口  │
└──────────────────────┬──────────────────────────────────────┘
                       │
┌──────────────────────▼──────────────────────────────────────┐
│              Tool Provider Layer                           │
│   Builtin · Docker App · External MCP · Internal MCP       │
│              (底层执行适配)                                 │
└──────────────────────┬──────────────────────────────────────┘
                       │
┌──────────────────────▼──────────────────────────────────────┐
│                 Agent Tool Catalog                        │
│   面向 LLM 的 tool schema · 描述压缩 · catalog 检索 · 意图规划│
└──────────────────────┬──────────────────────────────────────┘
                       │
┌──────────────────────▼──────────────────────────────────────┐
│              Runtime Access Layer                         │
│        Local Agent · Hermes · 其他 runtime                │
│           (按策略动态发现和调用能力)                          │
└─────────────────────────────────────────────────────────┘
```

---

## 二、能力分层体系

### 2.1 分层边界

| 层级 | 职责 | 边界规则 |
|------|------|----------|
| **Capability Core** | 能力注册、发现、调用、队列、审计 | 所有用户态 Agent/runtime/应用间调用必须经过此层 |
| **Tool Provider Layer** | 描述能力来自哪里、如何执行 | 不能成为用户 API 或 runtime 的直接入口 |
| **Agent Tool Catalog** | 面向 LLM 暴露"当前可以调用什么" | LLM 看到的是 tools，系统治理的是 capabilities |
| **Runtime Access Layer** | Hermes 等 runtime 的访问策略声明 | 只声明 allowed domains/denied permissions/max risk，不直接访问其他应用 socket |

### 2.2 Provider 类型

```typescript
enum ToolProviderKind {
  Builtin       = 1,  // 内置工具（NexusGen 原生）
  InternalMcp   = 2,  // 内部 MCP server（受限访问）
  ExternalMcp   = 3,  // 外部 MCP server（需权限校验）
  DockerApp     = 4,  // Docker 应用（通过能力 API 调用）
}
```

### 2.3 执行模式

```typescript
enum CapabilityExecutionMode {
  Sync     = 1,  // 同步执行，直接返回结果
  Async    = 2,  // 异步入队，返回 job
  SyncWait = 3,  // 同步等待模式，入队后轮询直到完成
}
```

### 2.4 Job 状态

```typescript
enum CapabilityJobStatus {
  Queued    = 1,  // 排队中
  Running   = 2,  // 执行中
  Succeeded = 3,  // 成功
  Failed    = 4,  // 失败
  Cancelled = 5,  // 取消
}
```

### 2.5 队列策略（所有能力共用）

```typescript
const CAPABILITY_QUEUE_POLICY = {
  globalMaxQueued:             500,   // 全局最大排队数
  globalMaxRunning:              4,   // 全局最大并发执行数
  userMaxQueued:               50,   // 单用户最大排队数
  userMaxRunning:                2,   // 单用户最大并发
  providerMaxQueued:           100,   // 单 provider 最大排队数
  providerMaxRunning:            2,   // 单 provider 最大并发
  capabilityMaxQueued:         100,   // 单能力最大排队数
  capabilityMaxRunning:          2,   // 单能力最大并发
  expensiveCapabilityMaxRunning: 1,   // 低优先级（priority ≤ 30）能力最大并发
  queuedDeadlineMs:  30 * 60 * 1000,   // 排队超时 30 分钟
  defaultTimeoutMs:          60_000,   // 默认执行超时 60s
  maxTimeoutMs:     5 * 60 * 1000,   // 最大超时 5 分钟
};
```

---

## 三、工具注册与清单

### 3.1 工具域（ToolDomain）

```typescript
type ToolDomain =
  | 'library'    // 资料库搜索/聚合
  | 'todo'      // 待办事项
  | 'diary'      // 灵感日记
  | 'file'      // 文件读写/文件夹/移动/重命名/删除
  | 'media'     // 媒体读取
  | 'document'   // 文档生成（PDF/Word/PPT/Excel/HTML）
  | 'memo'      // Memos 备忘录
  | 'memory'     // 活动记忆
  | 'download'  // BT/HTTP 下载
  | 'generation' // 生图
  | 'unknown';
```

### 3.2 完整工具清单（Built-in Tools）

#### 资料库（library）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `searchLibrary` | 统一搜索资料库（图片/视频/文档/音频/文件夹） | Query | Low | Fast | None |
| `aggregateLibrary` | 资料库统计（数量/大小/按类型或月份分组） | Query | Low | Fast | None |

#### 待办（todo）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `searchTodos` | 搜索待办 | Query | Low | Fast | None |
| `createTodo` | 创建待办 | Create | Low | Fast | Write |
| `updateTodo` | 更新待办（内容/优先级/截止/完成状态） | Update | Low | Fast | Write |
| `deleteTodo` | 删除待办 | Delete | Low | Fast | **Destructive** |
| `deleteAllTodos` | 删除全部待办 | Delete | Low | Fast | **Destructive** |

#### 日记（diary）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `searchDiaryEntries` | 搜索灵感日记 | Query | Low | Fast | None |
| `createDiaryEntry` | 创建日记 | Create | Low | Fast | Write |
| `readDiaryEntry` | 读取日记 | Read | Low | Fast | None |
| `updateDiaryEntry` | 更新日记（含 AI 草稿改写模式） | Update | Low | Fast | Write |
| `deleteDiaryEntry` | 删除日记 | Delete | Low | Fast | **Destructive** |
| `deleteAllDiaryEntries` | 删除全部日记 | Delete | Low | Fast | **Destructive** |

#### 文件管理（file）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `readLocalFile` | 读取文件预览/摘要 | Read | Low | Fast | None |
| `readLocalFileChunk` | 按 contentHandle 读取文件分块 | Read | Low | Fast | None |
| `summarizeLocalFileChunk` | MapReduce Map 阶段：生成分块摘要 | Read | Medium | Normal | None |
| `reduceLocalFileSummaries` | MapReduce Reduce 阶段：合并摘要 | Read | Medium | Slow | None |
| `selectToolResultItems` | 按句柄筛选上一步工具结果 | Query | Low | Fast | None |
| `deleteLocalFile` | 删除文件/文件夹 | Delete | Low | Fast | **Destructive** |
| `renameLocalFile` | 重命名文件 | Update | Low | Fast | Write |
| `createLocalFolder` | 创建文件夹 | Create | Low | Fast | Write |
| `deleteLocalFolder` | 删除文件夹 | Delete | Low | Fast | **Destructive** |
| `renameLocalFolder` | 重命名文件夹 | Update | Low | Fast | Write |
| `moveLocalFile` | 移动文件到目录 | Move | Low | Fast | Write |
| `writeLocalFile` | 生成文本文件草稿（txt/md/json/html） | Generate | Low | Fast | Draft |
| `generateHtml` | 生成 HTML 草稿页面 | Generate | Low | Fast | Draft |

#### 媒体（media）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `readLocalImage` | 读取图片元数据和展示路径 | Read | Low | Fast | None |

#### 文档生成（document）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `generatePdf` | 生成 PDF | Generate | Medium | Normal | Draft |
| `generateWord` | 生成 Word 文档（支持嵌入本地图片） | Generate | Medium | Normal | Draft |
| `generateExcel` | 生成 Excel 表格 | Generate | Medium | Normal | Draft |
| `generatePpt` | 生成 PowerPoint 演示文稿 | Generate | High | Slow | Draft |
| `createDocumentDraft` | 创建文档草稿（Word/PPT/PDF/Excel/HTML 分段生成） | Generate | Low | Fast | Draft |
| `appendDocumentDraftBlock` | 追加内容块到草稿（章节/幻灯片/工作表/HTML 区块） | Generate | Low | Fast | Draft |
| `finalizeDocumentDraft` | 完成草稿，生成 artifact | Generate | Medium | Normal | Draft |

#### 备忘录（memo）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `searchMemos` | 搜索 Memos 备忘录 | Query | Low | Fast | None |
| `createMemo` | 创建备忘录 | Create | Low | Fast | Write |
| `readMemo` | 读取备忘录详情 | Read | Low | Fast | None |
| `updateMemo` | 更新备忘录 | Update | Low | Fast | Write |
| `deleteMemo` | 删除备忘录 | Delete | Low | Fast | **Destructive** |
| `listMemoTags` | 列出已有标签 | Query | Low | Fast | None |

#### 活动记忆（memory）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `listActivityMemory` | 查询用户历史活动（搜索/打开/预览/下载/采纳/拒绝） | Query | Low | Fast | None |

#### 下载（download）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `searchDownloads` | BT 资源搜索 | Query | Low | Normal | None |
| `createDownloadJob` | 创建下载任务（BT/Transmission 或 HTTP/aria2） | Create | Medium | Normal | Write |
| `commitDownloadJob` | 提交下载任务（安全扫描后落盘） | Update | Low | Normal | Write |
| `listDownloadJobs` | 列出下载任务 | Query | Low | Fast | None |
| `pauseDownloadJob` | 暂停下载任务 | Update | Low | Fast | Write |
| `resumeDownloadJob` | 继续下载任务 | Update | Low | Fast | Write |
| `deleteDownloadJob` | 删除/取消下载任务 | Delete | Low | Fast | **Destructive** |

#### 图片生成（generation）

| 工具 ID | 用途 | 操作类型 | 成本 | 延迟 | 副作用 |
|---------|------|----------|------|------|--------|
| `generateImage` | 生成图片（调用已安装 image.generate 能力） | Generate | High | Slow | Draft |

---

## 四、Tool Manifest 协议

### 4.1 Manifest 文件位置

工具 manifest 定义在 `server/src/services/tools/manifests/` 目录下的 JSON 文件中：

```
manifests/
├── library.tools.json    # 资料库工具
├── todo.tools.json      # 待办工具
├── diary.tools.json     # 日记工具
├── file.tools.json      # 文件工具
├── media.tools.json     # 媒体工具
├── document.tools.json  # 文档生成工具
├── memo.tools.json      # Memos 工具
├── memory.tools.json    # 活动记忆工具
├── download.tools.json  # 下载工具
└── prompt-task-frame.lexicon.json  # Prompt Task Frame 词法
```

### 4.2 ToolManifest 类型定义

```typescript
interface ToolManifest {
  id: string;                          // 全局稳定工具 ID
  domain: ToolDomain;                  // 工具域
  capabilityIntent?: string;           // 跨应用能力契约（如 image.generate）
  label: string;                       // 中文显示名称
  aliases?: string[];                 // 别名（如 generatePresentation）
  description: string;                 // LLM 看到的工具描述（中文）
  handlerId: string;                  // 内部 handler 路由 ID（如 library.search）
  inputSchema: Record<string, any>;     // JSON Schema 参数定义
  confirmation?: 'none' | 'required';  // 是否需要用户确认
  pauseOnAmbiguousEntity?: boolean;    // 歧义时是否暂停等待确认
  resultFormatterId?: string;          // 结果格式化器 ID
  timeoutMs?: number;                  // 超时毫秒（默认按能力策略）
  visibleInProvider?: ('openai')[];    // 可见提供者
  catalog?: ToolCatalogMetadata;         // Catalog 元数据
}
```

### 4.3 Catalog 元数据

```typescript
interface ToolCatalogMetadata {
  tags?: string[];                    // 标签（用于语义匹配）
  outputFileTypes?: string[];          // 输出文件类型（如 ["pdf", "docx"]）
  intents?: ToolCatalogIntent[];        // 意图枚举
  examples?: string[];               // 正例
  negativeExamples?: string[];         // 负例
  entityTypes?: string[];             // 实体类型（如 ["file", "todo"]）
  operationKind?: ToolCatalogOperationKind;
  costClass?: ToolCatalogCostClass;
  latencyClass?: ToolCatalogLatencyClass;
  sideEffectLevel?: ToolCatalogSideEffectLevel;
}

// 操作类型
enum ToolCatalogOperationKind {
  Query      = 1,  // 搜索/查询
  Read      = 2,  // 读取
  Create    = 3,  // 创建
  Update    = 4,  // 更新
  Delete    = 5,  // 删除
  Move      = 6,  // 移动
  Generate  = 7,  // 生成
  Manage    = 8,  // 管理
}

// 成本等级
enum ToolCatalogCostClass {
  Low    = 1,
  Medium = 2,
  High   = 3,
}

// 延迟等级
enum ToolCatalogLatencyClass {
  Fast   = 1,
  Normal = 2,
  Slow   = 3,
}

// 副作用等级（决定工具规划时的安全策略）
enum ToolCatalogSideEffectLevel {
  None        = 1,  // 无副作用（只读查询）
  Draft       = 2,  // 生成草稿（不直接落盘）
  Write       = 3,  // 写入数据
  Destructive = 4,  // 删除/不可撤销操作
  External    = 5,  // 外部副作用（公网请求/下载）
}
```

### 4.4 CatalogIntent 意图枚举

```typescript
enum ToolCatalogIntent {
  Unknown             =  0,
  FileSearch          =  1,  // 文件搜索
  FileRead            =  2,  // 文件读取
  FileWrite           =  3,  // 文件写入
  FileMutation        =  4,  // 文件修改/移动/重命名
  Todo                =  5,  // 待办
  Diary               =  6,  // 日记
  Memo                =  7,  // 备忘录
  DocumentGeneration  =  8,  // 文档生成
  ImageGeneration    =  9,  // 生图
  MediaRead          = 10,  // 媒体读取
  AppManagement      = 11,  // 应用管理
  Statistics         = 12,  // 统计
  ActivityMemory      = 13,  // 活动记忆
  DownloadSearch     = 14,  // 下载搜索
  DownloadCreate     = 15,  // 创建下载任务
  DownloadManage     = 16,  // 下载管理
}
```

---

## 五、Capability Core API

### 5.1 API 路由

所有 API 需通过 `authMiddleware` 鉴权，用户身份注入 `userId`/`role`/`capabilities`/`scopes`。

#### 列出能力

```
GET /api/capabilities
```

返回当前用户可发现的、声明了 `exposure.userApi: true` 的能力列表。

#### 获取能力详情

```
GET /api/capabilities/{capabilityId}
```

#### 调用能力（同步/异步）

```
POST /api/capabilities/{capabilityId}/invoke
Content-Type: application/json
```

**请求体**：

```json
{
  "arguments": { ... },       // 工具参数
  "mode": 1                    // 1=sync, 2=async, 3=sync_wait（可选，默认按能力策略）
}
```

**mode 枚举**：
- `1`（或 `mode: 1`）：同步执行
- `2`（或 `async: true` / `mode: 2`）：异步入队
- `3`（或 `wait: true` / `mode: 3`）：同步等待（入队后轮询直到完成）

**同步响应**：

```json
{
  "mode": 1,
  "result": {
    "success": true,
    "files": [...],
    "total": 9,
    "message": "找到 9 个资料库资源"
  }
}
```

**异步响应**：

```json
{
  "mode": 2,
  "job": {
    "id": "uuid-xxx",
    "capabilityId": "searchLibrary",
    "status": 1,
    "priority": 0,
    "attempts": 0,
    "queuedAt": "2026-06-10T00:00:00Z"
  }
}
```

#### 查询 Job

```
GET /api/capabilities/-/jobs
GET /api/capabilities/-/jobs/{jobId}
```

**Job 状态枚举**：
- `1`：queued（排队中）
- `2`：running（执行中）
- `3`：succeeded（成功）
- `4`：failed（失败）
- `5`：cancelled（取消）

#### 取消 Job

```
POST /api/capabilities/-/jobs/{jobId}/cancel
```

#### 队列状态

```
GET /api/capabilities/-/queue/status
```

返回全局队列状态、各状态计数和按 key 分组的活跃计数。

### 5.2 Runtime Access API

用于 Agent runtime（如 Hermes）动态发现和调用能力。

#### 列出 runtime 可访问的能力

```
GET /api/capabilities/-/runtime-access/{runtimeId}
```

#### 调用 runtime 可访问的能力

```
POST /api/capabilities/-/runtime-access/{runtimeId}/{capabilityId}/invoke
```

runtime 通过自己的 `runtimeToolAccess` 策略过滤后，只能调用匹配的能力。

### 5.3 Tool Catalog API

#### 搜索工具

```
GET /api/capabilities/-/tools/search?keywords=pdf,搜索&intent=document&domain=file
```

#### 按意图解析工具

```
GET /api/capabilities/-/tools/by-intent/{intent}
```

#### 获取完整工具 Catalog

```
GET /api/capabilities/-/tools
```

---

## 六、MCP 适配协议

NexusGen MCP Adapter 将 Capability Core 的 runtime-access 接口暴露为标准 MCP Streamable HTTP 端点。

### 6.1 端点

```
POST /api/mcp/{runtimeId}
```

当前版本：`2025-03-26`

### 6.2 支持的方法

| 方法 | 说明 |
|------|------|
| `initialize` | 初始化连接 |
| `ping` | 保活 |
| `tools/list` | 列出该 runtime 可访问的工具（经过 `runtimeToolAccess` 策略过滤） |
| `tools/call` | 调用工具 |

### 6.3 tools/list

通过 `GET /api/capabilities/-/runtime-access/{runtimeId}` 获取过滤后的工具列表，返回 MCP 格式的 tool 列表。

### 6.4 tools/call

通过 `POST /api/capabilities/-/runtime-access/{runtimeId}/{capabilityId}/invoke` 调用，沿用原有权限、队列、审计、filegateway 与 generated artifact 交付逻辑。

### 6.5 生成的 Artifact 格式

MCP 响应中，生成的文件/图片/文档通过 `structuredContent` 返回：

```json
{
  "generatedArtifacts": {
    "items": []
  },
  "draftFile": {
    "previewUrl": "/api/generated-artifacts/.../preview",
    "downloadUrl": "/api/generated-artifacts/.../download",
    "saveUrl": "/api/generated-artifacts/.../save"
  }
}
```

客户端应使用 `structuredContent` 做 UI 卡片展示，`content` 仅作为人类可读摘要。

---

## 七、Agent Skill 系统

### 7.1 Skill 定义

Agent Skill 是注入到 Agent prompt 的上下文块，帮助 LLM 了解特定领域知识、使用约束和操作流程。

```typescript
interface AgentSkill {
  id: string;
  name: string;
  description: string;
  category: string;
  sourcePath: string;      // Skill 内容文件路径
  installPath: string;
  installed: boolean;
  cliDependencies: string[];
  state: 'active' | 'stopped' | 'available';
  relativePath?: string;
  stoppedPath?: string;
  sourceType: 'builtin' | 'local' | 'center';
  sourceUrl?: string;
  skillMdUrl?: string;
  tags?: string[];
  version?: string;
}

interface AgentSkillContextBlock {
  skillId: string;
  name: string;
  category: string;
  content: string;  // SKILL.md 文件内容
}
```

### 7.2 Skill 内容格式

Skill 内容通过 `SKILL.md` 文件定义，格式：

```markdown
---
name: photo-index
description: Legacy FG-CLIP-only photo search
category: media
---

# Photo Index

## Purpose
...（具体使用说明和约束）
```

### 7.3 Skill 加载链路

```
listActiveAgentSkillContextBlocks()
  ├── listAgentSkillsWithCenter()
  │     ├── listSkillRecords()      // 扫描本地 skill 目录
  │     ├── fetchCenterSkills()       // 从 center-gateway API 获取远程 skill
  │     └── getUserSkillStateMap()   // 用户启用状态
  ├── scoreSkillForPrompt()          // 按 prompt 相关性打分
  └── 返回 AgentSkillContextBlock[]    // 注入 Agent prompt（默认最多 3 个，最多 6 个）
```

### 7.4 Builtin Skill 路径

```typescript
const BUILTIN_SKILL_RELATIVE_PATHS: Record<string, string> = {
  'photo-index':       'media/photo-index',
  'photo-search-card': 'media/photo-search-card',
  'h5-photo-album':    'media/h5-photo-album',
};
```

### 7.5 Skill 与 Capability 的关系

Skill 和 Capability 是两个独立体系：

- **Skill**：注入到 Agent prompt 的知识块，帮助 LLM 理解领域约束和操作流程
- **Capability**：通过 Tool Manifest 声明的实际可调用能力

一个 Capability 可以被 Skill 引用，但不能在 Skill 中声明新的 Capability。

---

## 八、Agent Workflow 系统

### 8.1 Workflow 适用场景

当用户请求涉及**多步骤有依赖的工具调用**时，Agent 会自动将工具调用编排为 DAG 执行。

### 8.2 Workflow 规划器

#### 基于规则的规划器（agentWorkflowPlanner.ts）

- 检测工具调用序列是否需要 workflow（需要 2+ 个有依赖的工具）
- 自动处理 `sourceHandle`、`handleId`、`fileId` 的连接

#### LLM 规划器（agentWorkflowLlmPlanner.ts）

- 使用专门的 LLM 生成 DAG 结构
- 过滤不安全工具（`sideEffectLevel > Draft` 或需要 confirmation 的工具）
- 返回 `{ status: 'planned' | 'no_workflow' | 'failed', plan, confidence }`

### 8.3 Workflow 类型定义

```typescript
enum AgentWorkflowNodeKind {
  Tool = 1,
}

enum AgentWorkflowNodeStatus {
  Pending  = 1,
  Running  = 2,
  Succeeded = 3,
  Failed   = 4,
  Skipped  = 5,
}

interface AgentWorkflowToolNode {
  id: string;
  kind: AgentWorkflowNodeKind.Tool;
  dependsOn?: string[];    // 依赖节点 ID
  toolCallId?: string;
  toolName: string;       // 工具名
  args: Record<string, AgentWorkflowInput>;
}

interface AgentWorkflowPlan {
  id: string;
  label: string;
  nodes: AgentWorkflowNode[];
  context?: Record<string, unknown>;
}
```

### 8.4 Workflow 执行

```typescript
// agent-workflow/agentWorkflowExecutor.ts
export async function executeAgentWorkflow(input: ExecuteAgentWorkflowInput): Promise<ExecuteAgentWorkflowResult>
```

**关键特性**：
- **依赖排序**：拓扑排序 `orderedWorkflowNodes()`
- **并行执行**：默认最多 3 个节点并行 `DEFAULT_WORKFLOW_PARALLELISM = 3`
- **节点就绪检测**：`readyWorkflowNodes()` 检查依赖是否完成
- **Capability 集成**：通过 `executeCapabilityManagedToolCall()` 执行每个节点

### 8.5 Source Handle 传递

Workflow 中通过句柄传递搜索结果，避免完整 JSON 复制。节点间通过 `sourceHandle`/`handleId` 字段引用上游结果。

---

## 九、Prompt Task Frame 语义层

Prompt Task Frame 是 LLM 理解用户意图到工具调用的中间语义层。

### 9.1 Lexicon 文件

`prompt-task-frame.lexicon.json` 定义了：

```json
{
  "explicitOutputFileTypes": ["pdf", "docx", "xlsx", "pptx", "html", "txt", ...],
  "mimeOutputTypeAliases": { ... },
  "outputFileTypeAliases": { "word": "docx", "文档": "docx", ... },
  "operations": [...],       // 操作词
  "resourceTypes": [...],    // 资源类型
  "visualAttributes": [...],  // 视觉属性（人像等）
  "deliverableDefaults": [...],  // 默认输出格式
  "semanticPrototypes": [...]    // 语义原型（高权重模式）
}
```

### 9.2 操作词枚举

```json
{
  "search":    ["搜索", "查找", "找一下", "筛选", ...],
  "read":      ["打开", "读取", "预览", "open", "preview"],
  "generate":  ["生成", "创建", "generate", "create"],
  "count":     ["统计", "多少个", "count", "statistics"],
  "todo":      ["待办", "待办任务"],
  "diary":     ["日记", "diary"],
  "memo":      ["备忘", "memo"]
}
```

### 9.3 资源类型

```json
{
  "image":     ["图片", "照片", "image", "picture", "photo", "海报", "插画"],
  "video":     ["视频", "影片", "video", "movie"],
  "audio":     ["音频", "音乐", "audio", "music"],
  "document":  ["文档", "文稿", "报告", "document"],
  "download":  ["下载", "bt", "torrent", "magnet", "种子"]
}
```

### 9.4 语义原型（高权重模式）

```json
{
  "id": "image.person.search",
  "threshold": 0.58,
  "operations": ["search"],
  "resourceTypes": ["image"],
  "visualAttributes": ["person"],
  "texts": [
    "find photos that contain people or portraits",
    "找到有人物或人像的照片"
  ]
}
```

语义原型定义了高权重模式，当 prompt 匹配时系统会优先考虑对应工具。

---

## 十、Tool Result 与 Artifact 交付

### 10.1 Tool Result 规范化

所有工具执行结果都会经过 `normalizeToolResultForDelivery()` 规范化：

- 文件结果存入 SQLite snapshot（TTL 7 天），返回 `handleId`
- `clientResult` 包含最多 20 条压缩预览数据
- `modelSummary` 包含人类可读的摘要（含句柄引用）
- 生成的文件通过 `generatedArtifacts` 返回 artifact URL

### 10.2 工具结果快照表

```
table: tool_result_snapshots
  - id: string (UUID)
  - user_id: string
  - session_id: string | null
  - tool_name: string
  - kind: ToolResultHandleKind (1=Generic, 2=FileSet, 3=ArtifactSet, 4=TodoSet, 5=DiarySet, 6=Table)
  - label: string
  - item_count: number
  - payload_json: string (JSON with items + total)
  - created_at: string
  - expires_at: string

table: tool_result_snapshot_access_logs
  - id, snapshot_id, user_id, action, status, item_count, reason, created_at
```

### 10.3 selectToolResultItems 选择器格式

通过 `toolResultSnapshotService.selectToolResultItems()` 实现按句柄筛选：

```typescript
interface ToolResultSelector {
  predicates?: {
    field: ToolResultPredicateField;   // 1=name, 2=path, 3=mimeType, 4=extension, 5=resourceType, 6=updatedAt
    op: ToolResultPredicateOperator;      // 1=equals, 2=contains, 3=startsWith, 4=in, 5=>, 6=>=, 7=<, 8=<=
    value: any;                          // 单值或数组
  }[];
  logic?: ToolResultSelectorLogic;        // 1=AND, 2=OR
  offset?: number;
  limit?: number;
  sort?: {
    field: ToolResultPredicateField;
    direction: ToolResultSelectorSortDirection;  // 1=Asc, 2=Desc
  };
}
```

---

## 十一、环境契约

### 11.1 三种环境

| 环境 | 用途 | 数据来源 | 允许访问 |
|------|------|----------|----------|
| local simulator | 开发者本机开发和自动化测试 | fixture、临时 artifact、模拟用户上下文 | 只访问本地模拟 broker |
| device staging | NAS 设备安装前/安装后联调 | NexusGen staging API、真实权限、真实队列 | 只访问 NexusGen mediated API |
| release production | 应用市场正式发布 | NexusGen production API、真实用户授权 | 只访问 manifest 声明的受控能力 |

### 11.2 App Broker 协议

应用必须遵循统一的 broker 接口：

#### 读取文件

```http
POST /v1/files/read
Content-Type: application/json
```

```json
{
  "fileRef": { "id": "file-id" },
  "range": { "offset": 0, "limit": 1048576 }
}
```

#### 写入 artifact

```http
POST /v1/artifacts/create
Content-Type: application/json
```

```json
{
  "name": "generated.png",
  "mimeType": "image/png",
  "source": {
    "type": 1,
    "path": "/workspace/outputs/generated.png"
  }
}
```

`source.type`：`1`=本地工作区文件，`2`=远程 URL，`3`=inline small payload。

### 11.3 安装器生命周期

```json
{
  "component": {
    "installerRoot": "/opt/nas-stack/app-installers/example-runtime",
    "appRoot": "/opt/nas-stack/apps/example-runtime",
    "installScript": "scripts/install-app.sh",
    "continueScript": "scripts/continue-install.sh",
    "updateScript": "scripts/update-app.sh",
    "uninstallScript": "scripts/uninstall-app.sh"
  }
}
```

脚本参数：`--source-root <path> --install-root <path>`

安装状态枚举：
- `1`：安装或升级中
- `2`：已安装并处于 staged/stopped
- `3`：模型或外部资产待准备
- `4`：失败
- `5`：运行中

### 11.4 应用能力可用性探针

应用市场下载组件如果向 Agent/Hermes 暴露能力，必须为依赖外部配置、索引器、账号、模型、设备或后台资源的能力声明 `availabilityProbe`。主体只识别统一结构，不识别应用私有文案。

```json
{
  "agentCapabilities": [
    {
      "id": "example-search",
      "availabilityProbe": {
        "endpoint": {
          "type": "http",
          "path": "/v1/status"
        },
        "socketTransport": "unix_http",
        "socketPath": "/run/nas/example/runtime.sock",
        "timeoutMs": 5000,
        "cacheTtlMs": 30000
      }
    }
  ]
}
```

探针端点必须支持 `GET`，返回 numeric enum：

```json
{
  "runtimeStatus": 1,
  "capabilityStatus": 1,
  "reasonCode": 0,
  "configuredResourceCount": 1,
  "totalResourceCount": 3
}
```

`runtimeStatus`：`0`=Unknown，`1`=Ready，`2`=Starting，`3`=Error。

`capabilityStatus`：`0`=Unknown，`1`=Available，`2`=NotConfigured，`3`=Unavailable。

`reasonCode`：`0`=None，`1`=RuntimeUnavailable，`2`=EndpointUnreachable，`3`=AuthInvalid，`4`=NoConfiguredResources，`5`=DependencyMissing，`6`=HealthCheckFailed。

能力处于 `Available` 前不会进入模型工具集合；诊断类 status 工具不应声明自己的 `availabilityProbe`，否则会在未配置时隐藏诊断入口。

---

## 十二、开发检查清单

### 12.1 发布前必检项

- [ ] `agentCapabilities` 中每个 `id` 和 `toolName` 全局稳定且不冲突
- [ ] `inputSchema` 覆盖所有必填参数，无遗漏
- [ ] `requiredPermissions` 最小化，没有多申请权限
- [ ] 高风险能力设置 `confirmation: "required"`
- [ ] 慢能力支持异步调用，结果可通过 job 查询
- [ ] endpoint 只接受声明 schema 内的参数，不依赖隐藏环境变量
- [ ] 错误响应使用稳定 numeric code，不依赖自然语言错误文本
- [ ] 依赖外部配置或资源的能力声明 `availabilityProbe`，并返回统一 numeric enum 状态
- [ ] 不返回未脱敏的内部路径、密钥、token 或容器环境
- [ ] 安装、启动、停止、升级后能力仍可被注册表正确发现
- [ ] `app-store.json` 中 `domain` 使用系统定义的标准值，不使用应用名
- [ ] `capabilityIntent` 与系统已定义的 intent 对齐（参考 `toolCatalogIntent` 枚举）

### 12.2 本地开发完成前

- [ ] 应用可通过 local simulator 跑通所有声明能力
- [ ] 所有文件输入都是 `fileRef`，不是路径字符串
- [ ] 所有输出先进入 artifact draft
- [ ] 本地 fixture 不进入发布包
- [ ] 本地和发布使用同一套 endpoint 请求/响应结构

### 12.3 发布包清单

**必须包含**：
- `manifests/app-store.json`（含 `agentCapabilities`）
- runtime 代码和静态资源
- installer scripts（`installScript`/`updateScript`/`uninstallScript`）
- systemd 或 compose 定义
- 默认配置模板
- capability manifest

**不得包含**：
- `dev/local-app-broker.json`
- fixture 数据
- 本地 mock server
- 开发机绝对路径
- 未声明权限的访问脚本
- 一次性 seed 脚本

---

## 附录：旧文档差异对照

以下内容已在最新代码中**发生变化或新增**，旧文档（`first-party-marketplace-apps/docs/CAPABILITY_APP_DEVELOPMENT.md`）中的以下描述需要同步更新：

### A.1 新增/变化的能力

| 项目 | 旧描述 | 最新状态 |
|------|--------|----------|
| **ToolCatalogIntent** | 最多到 10 个 | 新增 `DownloadSearch=14`、`DownloadCreate=15`、`DownloadManage=16` |
| **Agent Workflow** | 旧文档未提及 | 新增完整 Workflow 系统（LLM Planner + 规则 Planner，并行度 3） |
| **selectToolResultItems** | 旧文档只简述 | 新增完整选择器格式（predicates/offset/limit/sort） |
| **Tool Result Snapshot** | 旧文档未提及 | 新增 SQLite snapshot 机制（TTL 7 天，句柄引用） |
| **Prompt Task Frame Lexicon** | 旧文档未提及 | 新增 `prompt-task-frame.lexicon.json` 语义原型系统 |
| **document.tools.json** | 旧文档未覆盖 | 新增 `createDocumentDraft`/`appendDocumentDraftBlock`/`finalizeDocumentDraft` 分段生成 |
| **memos.tools.json** | 旧文档未覆盖 | 新增完整 Memos 工具链（6 个工具） |
| **memory.tools.json** | 旧文档未覆盖 | 新增 `listActivityMemory` 活动记忆工具 |
| **aggregateLibrary** | 旧文档未覆盖 | 新增 `aggregateLibrary` 统计工具 |
| **CapabilityQueuePolicy** | 旧文档未提及 | 新增完整队列策略（WORKER_CONCURRENCY=2，SYNC_WAIT_BUFFER_MS=30s） |
| **CapabilityExposurePolicy** | 旧文档未提及 | 新增 `descriptorExposurePolicySnapshot` 暴露策略 |

### A.2 已稳定的枚举值

以下枚举已在代码中**稳定**，应用开发时应直接引用：

```typescript
// 操作类型（已稳定）
ToolCatalogOperationKind.Query = 1
ToolCatalogOperationKind.Read = 2
ToolCatalogOperationKind.Create = 3
ToolCatalogOperationKind.Update = 4
ToolCatalogOperationKind.Delete = 5
ToolCatalogOperationKind.Move = 6
ToolCatalogOperationKind.Generate = 7
ToolCatalogOperationKind.Manage = 8

// 副作用等级（已稳定）
ToolCatalogSideEffectLevel.None = 1
ToolCatalogSideEffectLevel.Draft = 2
ToolCatalogSideEffectLevel.Write = 3
ToolCatalogSideEffectLevel.Destructive = 4
ToolCatalogSideEffectLevel.External = 5

// 执行模式（已稳定）
CapabilityExecutionMode.Sync = 1
CapabilityExecutionMode.Async = 2
CapabilityExecutionMode.SyncWait = 3

// Job 状态（已稳定）
CapabilityJobStatus.Queued = 1
CapabilityJobStatus.Running = 2
CapabilityJobStatus.Succeeded = 3
CapabilityJobStatus.Failed = 4
CapabilityJobStatus.Cancelled = 5
```

### A.3 旧文档 `agentCapabilities.tool.endpoint.type` 变更

旧文档描述 `endpoint.type` 可选 `http`/`unix_http`。**最新代码中**：
- endpoint type 在 Tool Provider Layer 处理，manifest 中只需声明 `path`
- Unix socket transport 由 `socketTransport` 字段单独控制
- 应用应优先使用 HTTP transport

### A.4 旧文档权限枚举差异

旧文档列出的权限枚举值已整合到 `ToolPermission`：

```typescript
enum ToolPermission {
  FileRead         = "file_read",
  FileWrite        = "file_write",
  FileDelete       = "file_delete",
  MediaRead       = "media_read",
  AppManage       = "app_manage",
  AppToolCall     = "app_tool_call",
  ExternalMcpCall = "external_mcp_call",
  NetworkRequest  = "network_request",
  ShellRun       = "shell_run",
  SystemAdmin     = "system_admin",
}
```

> 注：旧文档中的 `file_read`/`file_write` 等使用下划线格式，已在代码中统一为蛇形命名。

### A.5 系统内置能力应用

`builtin_capability` 用于把 NexusGen 进程内已经实现、已经通过当前用户权限和统一网关执行的能力发布到应用市场。它不是运行时应用：

- 不声明 Docker 镜像、安装脚本、端口或私有工作区。
- 安装后只写入 `store_installed` 状态和 `agentCapabilities` 元数据。
- `agentCapabilities.tool.toolName` 可以引用已有内置工具；执行时仍使用 builtin provider。
- 适合文件操作这类必须绑定真实登录用户、ACL 和 file-gateway 的系统能力。
- 第三方或外部运行时应用不得使用 `builtin_capability`，也不得复用内置工具名。
