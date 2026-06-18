# Marketplace App Environment Contract

本文档面向 Marketplace 应用开发者，定义本地开发、设备联调、最终发布三种环境的边界。目标是让应用在本地可以模拟文件读取、artifact 保存、能力调用和队列行为，同时发布后不依赖本地路径、隐藏环境变量或宿主权限。

## 环境分层

应用必须同时满足三种环境：

| 环境 | 用途 | 数据来源 | 允许访问 |
| --- | --- | --- | --- |
| local simulator | 开发者本机开发和自动化测试 | fixture、临时 artifact、模拟用户上下文 | 只访问本地模拟 broker |
| device staging | NAS 设备安装前/安装后联调 | NexusGen staging API、真实权限、真实队列 | 只访问 mediated API |
| release production | 应用市场正式发布 | NexusGen production API、真实用户授权 | 只访问 manifest 声明的受控能力 |

同一个应用不能为三种环境维护三套不同业务逻辑。环境差异只能在 broker adapter 和配置文件中体现。

## 统一原则

应用能力不得直接依赖：

- 开发机绝对路径。
- NAS 宿主数据盘 mount。
- NAS 原始 Unix socket。
- Docker socket。
- 隐藏环境变量开关。
- 只有本地存在、发布包不存在的临时脚本。

应用应依赖：

- `manifests/app-store.json` 中声明的能力和权限。
- NexusGen App Broker 协议。
- 显式的 local dev config 文件。
- fixture 数据和模拟 artifact root。

## 路径管理契约

Marketplace 应用必须把路径按数据性质分层管理，不能把运行核心状态和用户数据盘混用。

### 路径分类

| 类型 | 默认宿主位置 | 容器内用途 | 说明 |
| --- | --- | --- | --- |
| installer state | `${NAS_STATE_DIR}/app-installers/<app-id>` | 不直接挂载，安装脚本读写 | 应用商店安装状态、进度、API key、runtime env、edge proxy fragment 等小型系统状态。 |
| runtime state | `${NAS_STATE_DIR}/apps/<app-id>` | `/opt/data`、`/state` 或应用自定义 state mount | SQLite、WAL、锁文件、session、插件安装目录、运行配置、任务队列、健康状态、日志索引等核心运行数据。 |
| runtime workspace | `${NAS_DOCKER_WORKSPACE_ROOT}/system/<app-id>` | `/workspace` | 长期运行容器的任务工作区、生成中间文件、可被 NexusGen 导入为 artifact draft 的临时产物。默认必须在系统盘本地目录。 |
| model / large asset | `${NAS_AI_MODEL_ROOT_HOST}/system/<app-id>` 或 `${NAS_WEED_MOUNT_HOST}/${NAS_AI_MODELS_REL}/system/<app-id>` | `/models`、只读 runtime source mount | 模型权重、runtime source、离线镜像相关大文件。 |

`NAS_STATE_DIR` 默认为 `/var/lib/nas`，属于系统盘用户数据目录。应用不得把 runtime state 默认放到
SeaweedFS/FUSE、用户文件区、AI workspace 或模型目录下。`NAS_DOCKER_WORKSPACE_ROOT` 默认为
`/var/lib/nas/workspaces`，用于容器可写工作区；它不是用户文件区，最终保存到用户空间时必须通过
NexusGen artifact/file-gateway 流程。

### 必须遵守

- SQLite、WAL、BoltDB、LevelDB、锁文件、session home、插件目录、长期配置和任务队列必须放在 runtime state。
- Docker compose 中的核心状态挂载必须来自 `${NAS_STATE_DIR}/apps/<app-id>` 派生路径。
- `/workspace` 必须来自 `${NAS_DOCKER_WORKSPACE_ROOT}` 派生路径；禁止默认 bind SeaweedFS/FUSE 子目录。
- `/workspace` 只用于任务工作区和待交付产物，产物保存仍必须通过 NexusGen artifact/file gateway 流程。
- 模型和大资源可以放在模型根目录，但运行时不得在模型目录写入任务状态、锁或 session。
- 安装器状态必须使用数字状态码和明确 JSON 字段，不得通过自由文本判断生命周期。
- 迁移旧路径时只能做确定性迁移：目标为空才移动旧目录；新旧两边都有内容时必须告警并停止自动合并。
- 容器 healthcheck 必须验证核心 state 与 `/workspace` 的实际读写能力，不能只检查 HTTP 进程存活。

### 禁止事项

- 禁止把应用核心状态默认放在 `${NAS_AI_WORKSPACE_ROOT_HOST}` 或 `${NAS_WEED_MOUNT_HOST}` 下。
- 禁止把长期运行容器的 `/workspace` 默认放在 SeaweedFS/FUSE 或用户文件区下。
- 禁止用隐藏环境变量把核心状态悄悄切回数据盘。
- 禁止在代码中 hardcode `/data/tank`、用户目录、SeaweedFS mount 或测试机路径。
- 禁止为了绕过挂载时序问题增加“失败后随便重试/兜底到另一路径”的救火逻辑。
- 禁止把下载请求、健康状态、任务 DB、插件状态写进用户产物目录。

### 推荐挂载形态

Docker runtime 应把核心状态和工作区拆成两个挂载：

```yaml
volumes:
  - type: bind
    source: "${APP_STATE_HOST:?APP_STATE_HOST must be resolved from NAS_STATE_DIR}"
    target: /state
  - type: bind
    source: "${APP_WORKSPACE_HOST:?APP_WORKSPACE_HOST must be resolved from NAS_DOCKER_WORKSPACE_ROOT}"
    target: /workspace
```

应用脚本应从 `/etc/nas/nas.env` 或 nas-config 读取 `NAS_STATE_DIR`、`NAS_DOCKER_WORKSPACE_ROOT`、
`NAS_AI_MODEL_ROOT_HOST` 等标准键，然后生成明确的 compose 变量。新增路径变量必须是安装契约的一部分，
不能作为临时调试开关。

## 本地开发配置

本地开发配置建议放在应用目录下的 `dev/local-app-broker.json`。该文件不进入发布包，发布包只能包含 manifest、runtime、installer、静态资源和测试过的默认配置模板。
通用单机模拟器见 [LOCAL_APP_SIMULATOR.md](./LOCAL_APP_SIMULATOR.md)。调用接入方案见
[CALL_INTEGRATION_GUIDE.md](./CALL_INTEGRATION_GUIDE.md)。当前支持能力契约见
[SUPPORTED_CAPABILITY_CONTRACT.md](./SUPPORTED_CAPABILITY_CONTRACT.md)。模型调用路径和
Agent runtime 到 AI Gateway 的配置归属见 [AI_MODEL_CALL_PATH.md](./AI_MODEL_CALL_PATH.md)。

示例：

```json
{
  "schemaVersion": 1,
  "mode": 1,
  "appId": "ai.sensenova-u1",
  "user": {
    "userId": "dev-user",
    "role": 1,
    "permissions": ["file_read", "file_write", "app_tool_call"]
  },
  "broker": {
    "baseUrl": "http://127.0.0.1:39080",
    "token": "dev-only-token"
  },
  "fixtures": {
    "fileRoot": "./dev/fixtures/files",
    "artifactRoot": "./dev/artifacts"
  }
}
```

`mode` 使用数字枚举：

- `1`：local simulator。
- `2`：device staging。
- `3`：release production。

应用启动时应通过显式参数读取本地配置：

```bash
./runtime --app-broker-config ./dev/local-app-broker.json
```

不要把本地配置路径做成隐式环境变量默认值。环境变量只能用于容器编排或系统服务注入已有配置路径，不能改变能力权限、文件访问策略或发布行为。

## App Broker 协议

本地模拟和正式发布都应暴露同一组 broker 能力。差异在实现，不在应用代码。

### 读取文件

应用拿到的输入应是文件引用，不是宿主路径。

```json
{
  "fileRef": {
    "id": "dev-file-1",
    "name": "input.png",
    "mimeType": "image/png"
  }
}
```

应用通过 broker 读取：

```http
POST /v1/files/read
Content-Type: application/json
```

```json
{
  "fileRef": {
    "id": "dev-file-1"
  },
  "range": {
    "offset": 0,
    "limit": 1048576
  }
}
```

本地 simulator 从 `fixtures.fileRoot` 读取映射文件；release production 由 NexusGen 校验用户权限后通过 file-gateway 读取。

### 写入 artifact

应用生成文件后先写入 artifact draft，不直接写用户文件区。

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

`source.type` 使用数字枚举：

- `1`：本地工作区文件。
- `2`：远程 URL。
- `3`：inline small payload。

返回：

```json
{
  "artifact": {
    "id": "artifact-dev-1",
    "mimeType": "image/png",
    "url": "/api/generated-artifacts/artifact-dev-1"
  }
}
```

用户是否保存到文件区由 NexusGen 控制，应用不能绕过用户确认或文件权限。

### 调用其他能力

应用如果需要调用系统能力，应通过 capability API，而不是直接调用其他应用容器。

```http
POST /v1/capabilities/invoke
Content-Type: application/json
```

```json
{
  "capabilityId": "generateImage",
  "mode": 2,
  "arguments": {
    "prompt": "A clean product image"
  }
}
```

`mode` 使用数字枚举：

- `1`：同步调用。
- `2`：异步 job。

本地 simulator 可以返回固定 fixture job；release production 由 NexusGen 写入 `capability_jobs` 并执行队列治理。

Agent runtime 应通过 NexusGen 的 mediated runtime access API 获取可用能力，不要在安装时
固化工具列表：

```http
GET /api/capabilities/-/runtime-access/{runtimeInstallId}
POST /api/capabilities/-/runtime-access/{runtimeInstallId}/{capabilityId}/invoke
```

该 API 会读取 runtime 的 `runtimeToolAccess`，再动态匹配当前能力注册表。先安装
runtime、后安装能力应用时，不需要重新安装 runtime。

支持标准 MCP 的 runtime 可以使用 NexusGen MCP Adapter 作为等价协议出口：

```http
POST /api/mcp/{runtimeInstallId}
```

该 endpoint 使用 MCP Streamable HTTP 的 JSON-RPC 请求格式，当前支持
`initialize`、`ping`、`tools/list` 和 `tools/call`。`tools/list` 的工具集合仍
来自 `runtimeToolAccess` 过滤后的 capability registry；`tools/call` 仍转发到
runtime access invoke，并沿用原有权限、队列、审计、filegateway 与 generated
artifact 交付逻辑。MCP Adapter 只是协议适配层，不能绕过 runtime 权限策略，也
不能直接读取宿主文件系统。

## 本地模拟要求

本地 simulator 必须模拟以下行为：

- 用户身份和权限。
- 文件读取成功、权限不足、文件不存在。
- artifact 创建成功和大小超限。
- capability 同步调用和异步 job。
- 队列满、运行超时、取消请求。
- provider 不可用。

本地 simulator 不需要模拟所有 NAS 服务，但必须覆盖应用声明能力中用到的 broker endpoint。

建议测试矩阵：

| 场景 | 期望 |
| --- | --- |
| 有 `file_read` 权限读取 fixture | 成功 |
| 无 `file_read` 权限读取 fixture | 返回权限错误 code |
| 生成 artifact | 返回 artifact id 和 url |
| 队列已满 | 返回 429 和稳定 numeric code |
| job 取消 | 返回状态 `5` |
| provider 超时 | job 状态变为 `4` |

## Device Staging

device staging 使用真实 NexusGen API，但可以使用 staging channel 的 app manifest。

要求：

- 使用与 release 相同的 app package。
- 使用 staging channel 发布 metadata。
- 权限确认、队列、artifact 保存都走真实服务。
- 只允许打开调试日志，不允许改变权限模型。

推荐流程：

```bash
cd nas_center/center-app-store
npm run seed:store-app -- \
  --channel beta \
  --manifest ../../first-party-marketplace-apps/apps/<app-id>/manifests/app-store.json
```

然后在 NAS 设备上从 beta channel 安装应用。

## Release Production

release production 只能消费已构建并上传的应用包。

发布包必须包含：

- `manifests/app-store.json`
- runtime 代码和静态资源
- installer scripts
- systemd 或 compose 定义
- 默认配置模板
- capability manifest

发布包不得包含：

- `dev/local-app-broker.json`
- fixture 数据
- 本地 mock server
- 开发机绝对路径
- 未声明权限的访问脚本
- 一次性 seed 脚本

Center App Store 只保存 manifest 解析后的 metadata、installer bundle URL、checksum 和版本。应用自己的安装脚本必须在应用包里，不得散落在 `center-app-store/scripts`。

## 应用开发者检查清单

本地开发完成前：

- 应用可通过 local simulator 跑通所有声明能力。
- 所有文件输入都是 `fileRef`，不是路径字符串。
- 所有输出先进入 artifact draft。
- 本地 fixture 不进入发布包。
- 本地和发布使用同一套 endpoint 请求/响应结构。

发布前：

- `app-store.json` 权限最小化。
- `agentCapabilities` 与实际 endpoint 一致。
- 慢任务默认可异步。
- 队列满、取消、超时有稳定错误码或状态码。
- 包内不包含开发配置和 mock 数据。
- Center App Store 使用通用 seed 脚本读取 manifest，不新增应用专用脚本。
