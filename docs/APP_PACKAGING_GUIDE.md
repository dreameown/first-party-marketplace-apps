# NexusGen 应用打包指南

> 本文档定义 NexusGen 第一方应用的市场打包规范、构建流程和部署模式。
> 包含 tar.gz 打包模式、Docker 镜像模式、以及 Center App Store 集成指南。
>
> 同步自最新代码（2026-06-11）。

---

## 目录

- [一、打包概述](#一打包概述)
- [二、打包模式](#二打包模式)
- [三、构建脚本规范](#三构建脚本规范)
- [四、打包流程详解](#四打包流程详解)
- [五、Center App Store 集成](#五center-app-store-集成)
- [六、发布包清单](#六发布包清单)
- [七、版本管理](#七版本管理)
- [八、常见问题](#八常见问题)

---

## 一、打包概述

### 1.1 打包目标

NexusGen 应用打包的目标是：

1. **可分发**: 生成标准格式的安装包，可通过 Center App Store 分发
2. **可验证**: 提供 SHA256 校验和，确保包完整性
3. **可追溯**: 版本号与 manifest 一致，支持升级/回滚
4. **最小化**: 只包含运行时必需文件，不含开发资源

### 1.2 打包原则

- 所有应用共享统一的打包基础设施
- 打包脚本遵循 `/opt/nas-stack/` 标准路径约定
- 同一应用不能维护本地/发布两套不同业务逻辑
- 发布包不得包含开发配置、fixture 数据、mock server
- 应用核心状态必须遵循 [路径管理契约](./APP_ENVIRONMENT_CONTRACT.md#路径管理契约)：runtime state 放在 `${NAS_STATE_DIR}/apps/<app-id>`，workspace 只放产物和任务工作文件

---

## 二、打包模式

### 2.1 模式一：tar.gz 归档模式（推荐）

**适用场景**: 纯脚本/配置型应用、轻量级运行时

**特点**:
- 单个 `.tar.gz` 文件，包含所有安装资源
- SHA256 校验确保完整性
- 可通过 HTTP URL 分发
- 安装时解压到 `/opt/nas-stack/apps/{app-id}/`

**目录结构**:

```
my-app/
├── manifests/
│   └── app-store.json       # 应用市场元数据
├── scripts/
│   ├── install-app.sh       # 安装脚本
│   ├── update-app.sh        # 升级脚本
│   ├── uninstall-app.sh     # 卸载脚本
│   └── build-package.sh     # 打包脚本（仅开发用）
├── docker-compose.yml       # Docker 编排（可选）
├── config/
│   └── default.env          # 默认配置模板
└── dist/                    # 构建输出目录
    ├── my-app_20260610.1.tar.gz
    └── my-app_20260610.1.tar.gz.sha256
```

### 2.2 模式二：Docker 镜像模式

**适用场景**: 需要独立运行时环境的应用（如 Hermes Agent）

**特点**:
- Docker registry 只是运行时制品来源之一
- 应用 manifest 使用 `artifacts` 声明 registry 镜像、离线 image tar、安装包 tar
- 支持离线安装（安装包内置 image tar，或由 Center/CDN 提供 per-platform tar）
- 多容器编排（docker-compose）

**目录结构**:

```
hermes-agent-runtime/
├── manifests/
│   └── app-store.json       # 包含 artifacts + 兼容 dockerImage 字段
├── scripts/
│   ├── install-app.sh       # 安装脚本
│   ├── install-systemd.sh   # systemd 服务配置
│   ├── start-runtime.sh     # 启动运行时
│   ├── stop-runtime.sh      # 停止运行时
│   └── build-package.sh     # 打包脚本
├── docker-compose.yml       # 多容器编排
├── proxy.Dockerfile         # API 适配器镜像
├── images/
│   └── hermes-agent-runtime-images.list  # 镜像候选列表
├── plugins/                  # 捆绑插件
├── skills/                   # 捆绑技能
├── ui/                       # Web UI 资源
└── dist/                     # 构建输出目录
```

### 2.3 模式三：混合模式

**适用场景**: 应用核心是 Docker 运行时，但需要额外配置/脚本

**示例**: Jackett Runtime

```
jackett-runtime/
├── manifests/
│   └── app-store.json       # 包含 artifacts + adapter 配置
├── scripts/
│   ├── install-app.sh
│   ├── install-adapter.sh    # Go adapter 安装
│   └── build-package.sh
├── adapter/                   # Go adapter 源码（构建后不包含）
├── docker-compose.yml
└── dist/
```

---

## 三、构建脚本规范

### 3.1 标准打包脚本模板

```bash
#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="${ROOT}/manifests/app-store.json"

# 从 manifest 读取版本号
VERSION="$(python3 - "${MANIFEST}" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(str(json.load(handle)["version"]).strip())
PY
)"

DIST_DIR="${ROOT}/dist"
PACKAGE_NAME="my-app_${VERSION}.tar.gz"
mkdir -p "${DIST_DIR}"
rm -f "${DIST_DIR}/${PACKAGE_NAME}" "${DIST_DIR}/${PACKAGE_NAME}.sha256"

# 使用 COPYFILE_DISABLE=1 确保 macOS 兼容
COPYFILE_DISABLE=1 tar \
  --exclude="./dist" \
  --exclude="./.DS_Store" \
  --exclude="._*" \
  --exclude="*/__pycache__" \
  --exclude="*.pyc" \
  -C "${ROOT}" \
  -czf "${DIST_DIR}/${PACKAGE_NAME}" \
  .

# 生成 SHA256 校验和
sha256sum "${DIST_DIR}/${PACKAGE_NAME}" >"${DIST_DIR}/${PACKAGE_NAME}.sha256"

echo "Package created: ${DIST_DIR}/${PACKAGE_NAME}"
```

### 3.2 构建入口脚本

`first-party-marketplace-apps/scripts/build-app.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ID="${1:-}"

if [[ -z "${APP_ID}" ]]; then
  echo "usage: $0 <app-id>" >&2
  exit 2
fi

APP_ROOT="${ROOT}/apps/${APP_ID}"
BUILD_SCRIPT="${APP_ROOT}/scripts/build-package.sh"

if [[ ! -x "${BUILD_SCRIPT}" ]]; then
  echo "missing executable build script: ${BUILD_SCRIPT}" >&2
  exit 1
fi

exec "${BUILD_SCRIPT}"
```

### 3.3 构建命令

```bash
# 构建单个应用
./scripts/build-app.sh hermes-agent-runtime
./scripts/build-app.sh jackett-runtime
./scripts/build-app.sh sensenova-u1-runtime

# 或直接执行应用的打包脚本
cd apps/my-app && ./scripts/build-package.sh
```

---

## 四、打包流程详解

### 4.1 tar.gz 打包流程

```text
┌─────────────────────────────────────────────────────────────────┐
│                      打包流程                                    │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  1. [准备] 确认 manifest/app-store.json 版本号                   │
│         │                                                        │
│         ▼                                                        │
│  2. [清理] 删除 dist/ 目录和 __pycache__                        │
│         │                                                        │
│         ▼                                                        │
│  3. [打包] tar -czf app_{version}.tar.gz .                      │
│         │                                                        │
│         ▼                                                        │
│  4. [校验] sha256sum > app_{version}.tar.gz.sha256              │
│         │                                                        │
│         ▼                                                        │
│  5. [输出] dist/app_{version}.tar.gz                            │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### 4.2 Docker 镜像打包流程

```text
┌─────────────────────────────────────────────────────────────────┐
│                    Docker 镜像打包流程                            │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  1. [准备] 确认 docker-compose.yml 和镜像配置                     │
│         │                                                        │
│         ▼                                                        │
│  2. [构建] docker build -t my-app:{version} .                   │
│         │                                                        │
│         ▼                                                        │
│  3. [测试] docker compose up -d && verify                       │
│         │                                                        │
│         ▼                                                        │
│  4. [推送] docker push registry/app:{version}                   │
│         │                                                        │
│         ▼                                                        │
│  5. [打包配置] 生成包含镜像引用的 app-store.json                 │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### 4.3 完整打包示例（Hermes Agent Runtime）

```bash
#!/bin/bash
set -euo pipefail

cd /Users/zhiguo/Documents/nas/TURN/first-party-marketplace-apps

# 构建 Hermes Agent Runtime
./scripts/build-app.sh hermes-agent-runtime

# 输出示例:
# Package created: apps/hermes-agent-runtime/dist/hermes-agent-runtime_20260609.2.tar.gz

# 验证校验和
sha256sum apps/hermes-agent-runtime/dist/hermes-agent-runtime_20260609.2.tar.gz
```

---

## 五、Center App Store 集成

### 5.1 manifest 结构

`manifests/app-store.json` 必须包含以下关键字段：

```json
{
  "schema_version": 1,
  "id": "app.unique-id",
  "name": "App Name",
  "version": "20260610.1",
  "type": "docker",
  "category": "ai",
  "isOfficial": true,
  "publisher": "Publisher Name",
  "dockerImage": "registry/image:tag",  // 兼容字段；新应用应同时声明 artifacts
  "artifacts": [
    {
      "id": "installer-package",
      "type": "installer_package",
      "componentId": "app.unique-id",
      "platform": "linux",
      "url": "https://installer.nexusgen.net/app-id/app-id_{version}.tar.gz",
      "sha256": "sha256-hash-here",
      "required": true,
      "metadata": {
        "version": "20260610.1",
        "archiveType": 1
      }
    },
    {
      "id": "runtime-image",
      "type": "docker_image_registry",
      "componentId": "app.unique-id",
      "dockerImage": "registry/image:tag",
      "required": true
    },
    {
      "id": "runtime-image-archive-linux-amd64",
      "type": "docker_image_archive",
      "componentId": "app.unique-id",
      "platform": "linux/amd64",
      "dockerImage": "registry/image:tag",
      "url": "https://installer.nexusgen.net/app-id/images/runtime-linux-amd64.tar",
      "archivePath": "downloads/images/app/linux-amd64.tar",
      "sha256": "sha256-hash-here",
      "required": false
    }
  ],
  "component": {
    "id": "app.unique-id",
    "installerRoot": "/opt/nas-stack/app-installers/app-id",
    "appRoot": "/opt/nas-stack/apps/app-id",
    "installScript": "scripts/install-app.sh",
    "updateScript": "scripts/update-app.sh",
    "uninstallScript": "scripts/uninstall-app.sh",
    "installerPackageUrl": "https://installer.nexusgen.net/app-id/app-id_{version}.tar.gz",
    "installerPackageSha256": "sha256-hash-here",
    "installerPackageVersion": "20260610.1",
    "installerPackageArchiveType": 1
  }
}
```

### 5.2 字段说明

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `id` | string | 是 | 全局唯一应用 ID |
| `version` | string | 是 | 应用版本号（格式：`YYYYMMDD.N`） |
| `type` | enum | 是 | `docker`、`ai_model` 或 `builtin_capability`。`builtin_capability` 只用于发布 NexusGen 进程内已经实现的系统能力，不允许携带 Docker 镜像、安装脚本或私有运行时。 |
| `category` | string | 是 | 应用分类（`ai`、`download`、`media` 等） |
| `component.installerRoot` | path | 是 | 安装器根目录 |
| `component.appRoot` | path | 是 | 应用运行根目录 |
| `component.installerPackageUrl` | url | 是 | 安装包下载地址 |
| `component.installerPackageSha256` | hash | 是 | 安装包 SHA256 校验和 |

### 5.2.1 artifacts 制品契约

`artifacts` 是应用交付的主契约，`dockerImage` 仅用于旧客户端兼容和展示。Center App Store 会把 `artifacts` 写入 `store_app_artifacts`，设备侧读取 `/api/apps` 时会收到同名数组。

| type | 用途 | 关键字段 |
|------|------|----------|
| `installer_package` | 应用安装包 tar/tar.zst | `url`、`sha256`、`metadata.version`、`metadata.archiveType` |
| `docker_image_registry` | 可从 registry 拉取的 Docker 镜像 | `dockerImage` |
| `docker_image_archive` | 离线 Docker image tar | `platform`、`dockerImage`、`archivePath` 或 `url` |
| `binary_archive` | CLI/二进制归档 | `platform`、`url`、`sha256` |
| `model_archive` | 模型权重或模型资源包 | `url`、`sha256`、`metadata` |
| `compose_bundle` | compose/systemd 等编排资源包 | `url` 或包内 `archivePath` |

平台字段使用 `os/arch` 形式，例如 `linux/amd64`、`linux/arm64`。安装器必须按目标机平台选择匹配 artifact；不能假设构建机和安装机架构一致。

设备侧 Docker 安装优先级：

1. 匹配当前目标平台的 `docker_image_archive`，存在时执行 `docker load -i`；该制品缺失或校验失败时直接报错。
2. 未声明匹配 tar 时，使用 `docker_image_registry` 或兼容字段 `dockerImage` 拉取镜像。
3. Local installer 应用可把包内相对路径写入 `archivePath`，路径根目录为安装器展开后的 `installerRoot`。
4. Local installer 声明 `docker_image_archive.url` 时，NAS 安装器会先按当前平台下载并校验该 tar，再物化到 `installerRoot` 内；若同时声明相对 `archivePath`，会落到该路径，若未声明则落到 `downloads/artifacts/{artifactId}.tar`。
5. NAS 安装器会在 `config/local-installer-artifacts.json` 写入已准备制品清单。应用脚本应从该清单生成运行时 layout，而不是自己再次推断下载路径。

Center Super Admin 的应用编辑页提供 `artifacts JSON 数组` 字段。运营修改应用时应同步维护该字段；`dockerImage` 只保留用于旧设备展示和单镜像兼容。

### 5.2.2 私有 Docker Registry 凭据

应用 manifest 只能声明镜像地址，不能携带 registry 密码、token 或 Docker config。私有 registry 凭据属于设备系统级 secret，由安装器或设备初始化流程统一放置；应用脚本只读取统一位置并执行 `docker login`。

推荐设备侧凭据文件：

```json
{
  "registries": [
    {
      "host": "docker.nexusgen.one",
      "username": "robot$nas_pull",
      "password": "<pull-password>"
    }
  ]
}
```

读取优先级：

1. 显式配置文件：`NAS_DOCKER_REGISTRY_CREDENTIALS_FILE`
2. 系统 secret：`$NAS_SECRETS_DIR/docker-registries.json`，默认 `/secret/docker-registries.json`
3. 系统配置：`$NAS_CONFIG_DIR/docker-registries.json`，默认 `/etc/nas/docker-registries.json`

应用包禁止把真实凭据写入 `app-store.json`、`install.defaults.json`、systemd unit、compose 文件或脚本默认值。若 registry 凭据缺失，应用应让 Docker pull 失败并暴露明确日志，设备初始化或安装器负责补齐系统级凭据。

### 5.2.3 能力可用性探针

所有从应用市场下载并向 Agent/Hermes 暴露工具的组件，都必须在 `agentCapabilities` 中为依赖配置、账号、索引器、模型、设备或外部服务的能力声明 `availabilityProbe`。该探针随 `app-store.json` 一起发布，不属于安装脚本私有逻辑。

探针端点必须返回统一 numeric enum，主体据此决定能力是否进入模型工具集合：

```json
{
  "runtimeStatus": 1,
  "capabilityStatus": 1,
  "reasonCode": 0,
  "configuredResourceCount": 1,
  "totalResourceCount": 3
}
```

`capabilityStatus=1` 表示能力可调用；`2` 表示应用已安装但还未完成业务配置；`3` 表示能力不可用。诊断类 status 工具保留为可调用入口，不应为自身声明探针。

### 5.3 一键发布到对象存储与 Center App Store

首选使用统一发布器，不再为每个应用单独写上传脚本。发布器负责：

1. 可选执行应用打包脚本，并把最终下载 URL 写入 `dist/app-store.packaged.json`
2. 计算安装包 SHA256，生成 `.sha256` sidecar
3. 上传安装包和 sidecar 到发布存储
4. 把 packaged manifest 发布到 Center App Store
5. 验证公开 App Store API 中的版本、URL、sha 和 artifacts

首次使用时复制示例配置，填写本机私有发布参数：

```bash
cd first-party-marketplace-apps
cp publish.config.example.json publish.config.json
mkdir -p .secrets
printf '%s' '<device-admin-password>' > .secrets/device-admin-password
chmod 600 .secrets/device-admin-password
```

`publish.config.json` 已被 `.gitignore` 忽略，不能提交到仓库。

#### 5.3.1 日常发布

```bash
cd first-party-marketplace-apps

# build -> upload -> app-store upsert -> public API verify
./scripts/publish-app.sh --profile shan-cloud --app jackett-runtime --build
./scripts/publish-app.sh --profile shan-cloud --app sensenova-u1-runtime --build
./scripts/publish-app.sh --profile shan-cloud --app hermes-agent-runtime --build
```

需要随包发布 Docker image tar 时：

```bash
./scripts/publish-app.sh \
  --profile shan-cloud \
  --app sensenova-u1-runtime \
  --build \
  --include-image-archives
```

只更新商店，不重新上传：

```bash
./scripts/publish-app.sh --profile shan-cloud --app jackett-runtime --skip-upload
```

只验证计划，不触碰远端：

```bash
./scripts/publish-app.sh --profile shan-cloud --app jackett-runtime --build --dry-run
```

#### 5.3.2 发布配置

```bash
{
  "profiles": {
    "shan-cloud": {
      "publicBaseUrl": "https://installer.nexusgen.net",
      "appPathTemplates": {
        "default": "{app}/{file}",
        "sensenova-u1-runtime": "{app}/{versionMajor}/{file}"
      },
      "upload": {
        "mode": "scp",
        "sshHost": "root@101.47.73.96",
        "remoteRoot": "/var/www/html/installer"
      },
      "appStore": {
        "adminBaseUrl": "http://device-admin.nexusgen.net",
        "username": "admin",
        "passwordFile": "./.secrets/device-admin-password"
      }
    }
  }
}
```

字段说明：

| 字段 | 说明 |
|------|------|
| `publicBaseUrl` | 安装包公开访问根 URL |
| `appPathTemplates.default` | 默认 URL 路径模板，支持 `{app}`、`{file}`、`{version}`、`{versionMajor}` |
| `upload.mode` | 当前支持 `scp` |
| `upload.remoteRoot` | 与 `publicBaseUrl` 对应的远端文件根目录 |
| `appStore.adminBaseUrl` | 管理后台地址 |
| `appStore.passwordFile` | 本地私有密码文件路径，不提交 |

#### 5.3.3 高级：直接 seed Center App Store

在能直接访问 center-app-store 内网 API、并且已经具备 JWT secret 的环境中，可以使用底层 seed 脚本：

```bash
cd nas_center/center-app-store
npm run seed:store-app -- \
  --channel stable \
  --manifest ../../first-party-marketplace-apps/apps/my-app/manifests/app-store.json
```

### 5.4 Center App Store 数据存储

Center App Store 保存以下解析后的 metadata：

```json
{
  "appId": "app.unique-id",
  "version": "20260610.1",
  "installerUrl": "https://installer.nexusgen.net/...",
  "checksum": "sha256:...",
  "metadata": {
    "name": "App Name",
    "category": "ai",
    "publisher": "Publisher"
  },
  "capabilities": [...],
  "publishedAt": "2026-06-10T00:00:00Z"
}
```

---

## 六、发布包清单

### 6.1 必须包含

| 文件/目录 | 说明 |
|-----------|------|
| `manifests/app-store.json` | 应用市场元数据 |
| `scripts/install-app.sh` | 安装脚本 |
| `scripts/update-app.sh` | 升级脚本 |
| `scripts/uninstall-app.sh` | 卸载脚本 |
| `docker-compose.yml` | Docker 编排（Docker 模式） |
| `config/default.env` | 默认配置模板 |

### 6.2 可选包含

| 文件/目录 | 说明 |
|-----------|------|
| `scripts/start-app.sh` | 启动脚本 |
| `scripts/stop-app.sh` | 停止脚本 |
| `scripts/continue-install.sh` | 继续安装脚本 |
| `scripts/install-systemd.sh` | systemd 配置安装 |
| `config/*.conf` | 服务配置文件 |
| `ui/` | Web UI 资源 |

### 6.3 禁止包含

| 文件/目录 | 原因 |
|-----------|------|
| `dev/` | 开发配置 |
| `test/` | 测试代码和数据 |
| `fixtures/` | 测试用 fixture |
| `mock-server/` | 本地 mock server |
| `*.pyc`, `__pycache__/` | Python 缓存 |
| `.DS_Store` | macOS 元数据 |
| `dist/` | 构建输出（已生成） |
| 开发机绝对路径 | 环境依赖 |

### 6.4 完整性检查脚本

```bash
#!/bin/bash
set -euo pipefail

APP_DIR="$1"
echo "Checking package integrity for: $APP_DIR"

# 检查必需文件
REQUIRED_FILES=(
  "manifests/app-store.json"
  "scripts/install-app.sh"
  "scripts/update-app.sh"
  "scripts/uninstall-app.sh"
)

for file in "${REQUIRED_FILES[@]}"; do
  if [[ ! -f "${APP_DIR}/${file}" ]]; then
    echo "ERROR: Missing required file: $file"
    exit 1
  fi
done

# 检查禁止文件
FORBIDDEN_PATTERNS=(
  "dev/"
  "test/"
  "fixtures/"
  "__pycache__"
  ".DS_Store"
)

for pattern in "${FORBIDDEN_PATTERNS[@]}"; do
  if find "${APP_DIR}" -name "${pattern}" -type f 2>/dev/null | grep -q .; then
    echo "ERROR: Forbidden pattern found: $pattern"
    exit 1
  fi
done

echo "Package integrity check passed"
```

---

## 七、版本管理

### 7.1 版本号格式

```
格式: YYYYMMDD.N
示例: 20260610.1, 20260610.2, 20260611.1

- YYYYMMDD: 发布日期
- N: 当日第 N 次发布（从 1 开始）
```

### 7.2 版本升级规则

1. **主版本递增**: 重大架构变更、API 不兼容
2. **次版本递增**: 新增功能、配置变更
3. **补丁版本递增**: Bug 修复、文档更新

### 7.3 manifest 版本同步

```bash
#!/bin/bash
# 更新所有应用的版本号

NEW_VERSION="20260610.1"
APPS=(
  "hermes-agent-runtime"
  "jackett-runtime"
  "sensenova-u1-runtime"
)

for app in "${APPS[@]}"; do
  manifest="apps/${app}/manifests/app-store.json"
  if [[ -f "$manifest" ]]; then
    python3 - "$manifest" "$NEW_VERSION" <<'PY'
import json
import sys
path, version = sys.argv[1], sys.argv[2]
with open(path, "r+") as f:
    data = json.load(f)
    data["version"] = version
    data["component"]["installerPackageVersion"] = version
    f.seek(0)
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.truncate()
print(f"Updated {path} to version {version}")
PY
  fi
done
```

---

## 八、常见问题

### Q1: 打包后文件权限丢失

**原因**: macOS 的 `cp -R` 可能不保留权限

**解决**: 使用 `tar` 打包，它会保留权限信息

### Q2: Docker 镜像拉取超时

**原因**: 网络问题或镜像仓库不可达

**解决**: 在 `images/` 目录提供镜像候选列表

### Q3: SHA256 校验失败

**原因**: 下载不完整或文件损坏

**解决**: 重新下载安装包，并验证校验和

### Q4: 安装后权限不足

**原因**: 应用目录权限不正确

**解决**: 确保 `install-app.sh` 中设置正确的目录权限

---

## 相关文档

- [能力开发文档](./CAPABILITY_APP_DEVELOPMENT.md) - 能力 manifest 和 API 规范
- [测试规范](./APP_CAPABILITY_TESTING.md) - 测试打包后的应用
- [操作规范](./APP_OPERATION_SPEC.md) - 运维操作标准
- [环境契约](./APP_ENVIRONMENT_CONTRACT.md) - 环境配置规范
