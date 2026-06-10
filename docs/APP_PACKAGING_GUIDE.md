# NexusGen 应用打包指南

> 本文档定义 NexusGen 第一方应用的市场打包规范、构建流程和部署模式。
> 包含 tar.gz 打包模式、Docker 镜像模式、以及 Center App Store 集成指南。
>
> 同步自最新代码（2026-06-10）。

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
- 预构建 Docker 镜像，上传到镜像仓库
- 应用包中包含镜像 tag 和拉取策略
- 支持离线安装（镜像预加载）
- 多容器编排（docker-compose）

**目录结构**:

```
hermes-agent-runtime/
├── manifests/
│   └── app-store.json       # 包含 dockerImage 字段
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
│   └── app-store.json       # 包含 dockerImage + adapter 配置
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
  "dockerImage": "registry/image:tag",  // Docker 模式需要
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
| `type` | enum | 是 | `docker` 或 `script` |
| `category` | string | 是 | 应用分类（`ai`、`download`、`media` 等） |
| `component.installerRoot` | path | 是 | 安装器根目录 |
| `component.appRoot` | path | 是 | 应用运行根目录 |
| `component.installerPackageUrl` | url | 是 | 安装包下载地址 |
| `component.installerPackageSha256` | hash | 是 | 安装包 SHA256 校验和 |

### 5.3 发布到 Center App Store

#### 5.3.1 Staging 频道发布

```bash
cd nas_center/center-app-store
npm run seed:store-app -- \
  --channel beta \
  --manifest ../../first-party-marketplace-apps/apps/my-app/manifests/app-store.json
```

#### 5.3.2 Production 频道发布

```bash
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
