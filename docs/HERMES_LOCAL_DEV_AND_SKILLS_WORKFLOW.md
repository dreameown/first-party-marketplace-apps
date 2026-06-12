# Hermes 单机模拟与 Skills 开发打包流程

本文档面向 `first-party-marketplace-apps` 的应用开发者，说明如何在不安装完整
NexusGen 主体系统的情况下开发、测试 Hermes Agent Runtime，以及 Hermes app-scoped
skills 从安装验证、开发调整到发布打包的操作规范。

Hermes 是独立 marketplace runtime，不是 NexusGen 系统技能包，也不是普通工具能力。
本地开发必须复用正式的 App Broker、runtime access 和 MCP 边界，不能为了调试绕过
manifest、权限、artifact draft 或 capability registry。

## 一、开发边界

### 1.1 三层环境

| 环境 | 用途 | 入口 | 约束 |
| --- | --- | --- | --- |
| 单机模拟 | 本机开发、协议调试、自动化验证 | local App Broker | 只读 fixture，只写本地 artifact draft |
| 设备联调 | NAS 设备 beta channel 验证 | NexusGen staging API | 使用真实用户、真实权限和真实队列 |
| 发布验收 | 应用市场正式包验证 | NexusGen production API | 只消费构建产物和 manifest 声明 |

`mode` 必须使用数字枚举：

| 值 | 名称 |
| --- | --- |
| `1` | 单机模拟 |
| `2` | 设备联调 |
| `3` | 发布验收 |

应用代码不应该根据文本状态判断环境，也不应该用隐藏环境变量改变权限模型。环境差异
只能存在于显式配置、broker adapter 和部署编排中。

### 1.2 Hermes 的硬边界

Hermes runtime 本地和生产都遵守同一组边界：

- 不挂载宿主 Docker socket。
- 不挂载 NAS 数据盘。
- 不直接访问 `/run/nas` 原始 socket。
- 不把 Hermes skills 注册进 NexusGen 系统 skill 列表。
- 不把生产能力写死进 Hermes 本地工具列表。
- 文件读取通过 NexusGen mediated API 或 fixture `fileRef`。
- 生成结果先进入 artifact draft，由用户确认保存。

## 二、单机模拟状态开发流程

### 2.1 启动 local App Broker

从 `first-party-marketplace-apps` 根目录启动 Hermes 本地 profile：

```bash
./scripts/run-app-dev-profile.sh hermes-agent-runtime
```

该命令读取：

```text
apps/hermes-agent-runtime/dev/local-app-broker.json
```

默认监听：

```text
http://127.0.0.1:39080
```

本地 token：

```http
Authorization: Bearer dev-only-token
```

健康检查：

```bash
curl http://127.0.0.1:39080/healthz
```

### 2.2 Hermes 本地调试入口

Hermes 的 platform capability 调试必须指向本地模拟器：

```text
MCP endpoint:    http://127.0.0.1:39080/api/mcp/agent.hermes-runtime
Runtime access:  http://127.0.0.1:39080/api/capabilities/-/runtime-access/agent.hermes-runtime
```

模型推理是另一条路径。单机开发时可以把 Hermes 的 OpenAI-compatible 模型配置指向
本机或远端开发模型：

```text
OPENAI_BASE_URL=http://127.0.0.1:8000/v1
HERMES_MODEL_ID=dev-chat-model
```

这两个值只用于模型推理，不允许用模型 endpoint 绕过文件读取、artifact draft、
runtime access 或 capability 权限治理。

### 2.3 本地 profile 的状态来源

Hermes 本地 profile 由 `dev/local-app-broker.json` 定义，关键字段包括：

| 字段 | 含义 |
| --- | --- |
| `mode` | 固定为 `1`，模拟器只接受单机模拟模式 |
| `runtimeInstallId` | Hermes runtime id，当前为 `agent.hermes-runtime` |
| `manifestPath` | 指向 app manifest，用于按生产策略过滤本地能力 |
| `fixtures.fileRoot` | 本地只读 fixture 根目录 |
| `fixtures.workspaceRoot` | Hermes 生成文件的模拟 workspace |
| `fixtures.artifactRoot` | 本地 artifact draft 输出目录 |
| `capabilities` | 本地模拟 capability registry |

本地能力名称如 `vendor.hermesDev.lookup`、`vendor.hermesDev.renderDraft`、
`vendor.hermesDev.imageGenerate` 只用于开发验证，不能复制到生产 manifest。

### 2.4 状态枚举

异步 job 状态必须使用数字枚举：

| 值 | 名称 |
| --- | --- |
| `1` | queued |
| `2` | running |
| `3` | succeeded |
| `4` | failed |
| `5` | cancelled |

artifact source 类型必须使用数字枚举：

| 值 | 名称 |
| --- | --- |
| `1` | workspace file |
| `2` | remote URL |
| `3` | inline payload |

文档、测试和实现都应该围绕这些稳定枚举写断言，不用 `"success"`、`"running"` 这类
文本状态作为机器判断条件。

## 三、单机模拟测试流程

### 3.1 Runtime access 能力发现

验证 Hermes 在当前 manifest 策略下能看到哪些能力：

```bash
curl -H "Authorization: Bearer dev-only-token" \
  "http://127.0.0.1:39080/api/capabilities/-/runtime-access/agent.hermes-runtime" | jq '.'
```

检查点：

- 返回能力必须来自 `dev/local-app-broker.json` 的 `capabilities`。
- 过滤结果必须符合 `manifests/app-store.json` 的 `runtimeToolAccess`。
- 未声明 domain、intent 或风险超限的能力不能出现。

### 3.2 MCP initialize

```bash
curl -X POST \
  -H "Authorization: Bearer dev-only-token" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 1,
    "method": "initialize",
    "params": {
      "protocolVersion": "2025-03-26",
      "clientInfo": {"name": "hermes-local-dev", "version": "1.0.0"}
    }
  }' \
  "http://127.0.0.1:39080/api/mcp/agent.hermes-runtime" | jq '.'
```

### 3.3 MCP tools/list

```bash
curl -X POST \
  -H "Authorization: Bearer dev-only-token" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 2,
    "method": "tools/list",
    "params": {}
  }' \
  "http://127.0.0.1:39080/api/mcp/agent.hermes-runtime" | jq '.'
```

检查点：

- 工具列表由 runtime access 过滤后的 capability registry 生成。
- Hermes 不需要安装 NexusGen 专用本地 tool plugin。
- 工具名稳定，不依赖隐藏启动参数。

### 3.4 MCP tools/call

以本地 fixture 图像生成能力为例：

```bash
curl -X POST \
  -H "Authorization: Bearer dev-only-token" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": 3,
    "method": "tools/call",
    "params": {
      "name": "vendor.hermesDev.imageGenerate",
      "arguments": {
        "prompt": "clean product image"
      }
    }
  }' \
  "http://127.0.0.1:39080/api/mcp/agent.hermes-runtime" | jq '.'
```

如果工具名发生变化，以 `tools/list` 返回值为准。不要在 Hermes 侧写死 dev fixture
工具名。

### 3.5 Artifact draft 验证

生成文件应先写入 `fixtures.workspaceRoot`，再通过 broker 创建 artifact draft。
模拟器会复制到 `fixtures.artifactRoot` 并返回 draft URL。

测试时确认：

- 输出路径位于 workspace 内。
- artifact 大小不超过 `fixtures.maxArtifactBytes`。
- 返回值包含 artifact id、name、mimeType、size、url。
- 没有直接写入用户文件区的逻辑。

## 四、Hermes Skills 安装与测试规范

### 4.1 Skills 的归属

Hermes skills 是 app-scoped 资源。当前官方可选 skill library 位于：

```text
apps/hermes-agent-runtime/skills/hermes-official/
```

manifest 需要在两个位置声明同一套 app-scoped skill 元数据：

```text
skills
component.skills
```

这两个声明用于应用市场展示、安装和 runtime 挂载。它们不代表 NexusGen 系统 skill
注册，也不能被主体 shell 当成全局系统技能加载。

### 4.2 官方 skills 安装命令

在 Hermes runtime 内使用官方 Hermes CLI 管理可选 skills：

```bash
hermes skills browse --source official
hermes skills install official/<category>/<skill>
hermes skills reset <name>
hermes skills reset <name> --restore --yes
```

安装和 reset 的目标应该是 Hermes runtime 的持久数据目录，不能写入 app 安装目录。
原因是 app 更新会替换安装包内容，但不能删除用户选择安装的 runtime skills。

### 4.3 GitHub tree skills 安装

GitHub tree 类型的 skill 安装必须通过 Hermes runtime job queue：

```text
nas_enqueue_runtime_job
```

主 Hermes turn 只负责入队和轮询，后台 worker 负责 clone、扫描和安装。

安装边界：

- 只扫描包含 `SKILL.md` 的目录。
- 目标内容上限为 256 MiB。
- 文件数量上限为 4096。
- 安装结果写入 Hermes 持久数据 home。
- 不把临时 clone 目录放进 release 包。
- 不在项目中新增一次性安装脚本。

网络访问需要通过 Hermes app-scoped 网络策略配置，不要改客户 Docker daemon mirror。

### 4.4 Skills 开发规范

开发或修改 Hermes bundled skill 时遵守：

- 每个 skill 目录必须有 `SKILL.md`。
- `SKILL.md` front matter 中的 `version` 应与本次 Hermes 包版本策略一致。
- `metadata.hermes.sourceType`、`trustLevel`、`loadMode` 使用数字枚举。
- skill 内容只描述 Hermes runtime 内行为，不承诺宿主文件、Docker 或 NAS socket 权限。
- skill 需要调用平台能力时，应通过 MCP 注册的 NexusGen capability 工具。
- 不能在 release 目录散落测试程序、临时脚本或 fixture。
- 不能用 hardcode 路径指向开发机目录。

### 4.5 Skills 本地验证

本地验证顺序：

1. 启动 local App Broker。
2. 通过 `tools/list` 确认 Hermes 可见的 NexusGen mediated tools。
3. 在 Hermes runtime 内浏览或安装目标 skill。
4. 用一个最小任务触发该 skill。
5. 确认 skill 产生的文件进入 workspace，并通过 artifact draft 返回。
6. 确认没有新增系统级 NexusGen skill、host mount 或隐藏环境变量依赖。

建议记录的验证结果：

| 项目 | 期望 |
| --- | --- |
| skill 元数据 | `sourceType`、`trustLevel`、`loadMode` 为数字枚举 |
| 能力发现 | 只出现 runtime policy 允许的工具 |
| 文件读取 | 只读取 fixture `fileRef` 或 mediated file gateway |
| 文件输出 | 只写 workspace，再创建 artifact draft |
| 取消行为 | Hermes turn 可取消，队列进入 drain window |
| 重装行为 | app 重新安装不删除用户安装的 skills |

## 五、Hermes 打包规范

### 5.1 构建命令

从 `first-party-marketplace-apps` 根目录构建：

```bash
./scripts/build-app.sh hermes-agent-runtime
```

或从 app 目录构建：

```bash
cd apps/hermes-agent-runtime
./scripts/build-package.sh
```

产物写入：

```text
apps/hermes-agent-runtime/dist/
```

当前打包脚本会排除：

- `dist`
- `.DS_Store`
- AppleDouble `._*`
- `__pycache__`
- `*.pyc`

这不是完整发布白名单。发布前如果仍能在归档中看到 `dev/`、fixture、workspace 或
artifact 本地输出，必须先调整统一构建脚本的排除规则，再重新构建，不要手工改包。

### 5.2 打包前检查

构建前至少检查：

- `manifests/app-store.json` 的 `version`、`installerPackageVersion` 与包版本一致。
- `installerPackageUrl` 和 `artifacts[].url` 指向同一版本安装包。
- `installerPackageSha256` 和 `artifacts[].sha256` 在发布前更新为实际构建值。
- `skills` 与 `component.skills` 内容一致。
- `agentRuntime.skillInjection` 为 `false`。
- `agentRuntime.hostDockerSocket` 为 `false`。
- `agentRuntime.hostFilesystemMount` 为 `false`。
- `runtimeToolAccess.defaultMode` 为 deny 语义，允许项显式列出。
- `dev/`、fixture、workspace、artifact 本地输出不进入正式发布载荷。

如果需要更改打包排除规则，应修改统一构建脚本，不要在 app 目录临时放脚本或手工删文件。

### 5.3 构建后校验

查看包和校验文件：

```bash
ls -la apps/hermes-agent-runtime/dist/
cat apps/hermes-agent-runtime/dist/hermes-agent-runtime_*.tar.gz.sha256
```

检查包内容：

```bash
tar -tzf apps/hermes-agent-runtime/dist/hermes-agent-runtime_*.tar.gz | sort | less
```

重点确认：

- 包含 `manifests/app-store.json`。
- 包含 `skills/hermes-official/SKILL.md`。
- 包含 `scripts/install-app.sh`、`scripts/start-runtime.sh`、`scripts/stop-runtime.sh`。
- 不包含 `dist/`。
- 不包含本地 artifact 输出。
- 不包含临时 clone、cache、测试 fixture 或开发机绝对路径。

### 5.4 发布包安装验证

安装验证使用现有 installer：

```bash
sudo /opt/nas-stack/app-installers/hermes-agent-runtime/scripts/install-app.sh
```

启动或重启：

```bash
sudo /opt/nas-stack/apps/hermes-agent-runtime/scripts/start-runtime.sh
```

卸载：

```bash
sudo /opt/nas-stack/apps/hermes-agent-runtime/scripts/uninstall-app.sh
```

安装验证关注：

- systemd service 存在。
- edge-proxy fragment 写入并可被移除。
- Hermes web endpoint 可访问。
- AI gateway proxy 只走 compose-internal HTTP endpoint。
- app-scoped skills 只在 Hermes runtime 内可见。
- 用户安装的 runtime skills 位于持久数据目录，更新 app 后仍保留。

## 六、禁止事项

- 禁止为单机模拟新增项目散落脚本。
- 禁止把 fixture、workspace、artifact 输出放入 release 包。
- 禁止在代码里 hardcode 开发机路径、生产 token 或模型地址。
- 禁止使用文本状态作为机器判断条件。
- 禁止通过隐藏环境变量开启额外权限。
- 禁止绕过 runtime access 直接调用其他 app 容器。
- 禁止把 Hermes skills 注入 NexusGen 系统 skills。
- 禁止为了某个测试场景加入临时兜底参数。

这套流程的目标是：本地调试足够快，但每一步都贴着生产协议走。这样开发阶段测到的
能力发现、工具调用、artifact 交付和 skills 安装行为，才会在设备联调和正式发布时
保持一致。
