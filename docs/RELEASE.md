# State of Me 发布、安装包与签名指南

本文档说明 `state-of-me` 的自动化发布流水线（`.github/workflows/release.yml`）、Windows InnoSetup 安装包与自动更新机制，以及 Android 正式签名与 R8 缩包配置。

## 1. 触发与预检门禁

1. 推送匹配 `v*.*.*` 的 Git 标签（或手动触发 `workflow_dispatch`）。
2. `preflight` 任务校验标签与根目录 `VERSION` 完全一致（例如 `v0.18.0` 对应 `VERSION=0.18.0`），并运行：
   - `python scripts/check_versions.py`
   - `python scripts/check_contracts.py`

## 2. 发布产物矩阵

- **多架构容器镜像**：基于 `deploy/Dockerfile` 构建 `linux/amd64` 与 `linux/arm64` 镜像并推送至 `ghcr.io/<owner>/<repo>:<tag>`（非预发布版本同时更新 `:latest`）。
- **Halo 挂件独立脚本**：`state-of-me-widget-v<ver>.js`（由 `web/` 独立 IIFE 构建产物 `server/web/dist/widget.js` 生成）。
- **AstrBot 插件包**：`state-of-me-astrbot-v<ver>.zip`（打包 `integrations/astrbot/`，自动排除 `__pycache__`、`*.pyc` 与 `test_*.py`）。
- **Android 正式签名 APK**：`state-of-me-android-v<ver>.apk`。
- **Windows 安装包与自动更新清单**：`StateOfMe-Setup-v<ver>-win-x64.exe` 与 `latest.json`。
- **校验文件**：`SHA256SUMS.txt` 覆盖全部发布附件。

## 3. Windows 安装包与自动更新

- 安装脚本：`deploy/windows/state-of-me.iss`（InnoSetup 6）。
- 核心行为：
  - 定义单实例互斥锁 `AppMutex=Local\StateOfMe.Desktop` 与 `CloseApplications=yes`。
  - 安装及卸载前通过 `[Code]` 终止运行中的 `StateOfMe.exe` 与无头后台进程 `StateOfMe.Worker.exe`，避免文件占用导致升级失败。
  - 免管理员权限（`PrivilegesRequired=lowest`）安装 Flutter 桌面端（`StateOfMe.exe`）、自包含 `StateOfMe.Worker.exe`、`assets/icons/*.ico`、`THIRD-PARTY.md` 与 `LICENSE` 至 `%LOCALAPPDATA%\StateOfMe\app`。
  - 保留已有的 `%LOCALAPPDATA%\StateOfMe\settings.json` 与 DPAPI 凭据。
  - 提供可选桌面快捷方式与开机启动任务；若此前已开启开机启动（注册表或 `settings.json`），安装/升级后自动将 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\StateOfMe` 迁移到当前安装路径。
- 自动更新清单（`latest.json`，由 `scripts/build_release_manifest.py` 生成）：
  ```json
  {
    "version": "0.18.0",
    "published_at": "2026-12-10T00:00:00Z",
    "windows": {
      "x64": {
        "url": "https://github.com/newcovid/state-of-me/releases/download/v0.18.0/StateOfMe-Setup-v0.18.0-win-x64.exe",
        "sha256": "..."
      }
    }
  }
  ```
- 客户端 `clients/flutter/lib/services/update_checker.dart` 默认从 `https://github.com/newcovid/state-of-me/releases/latest/download/latest.json` 读取清单（支持在设置中覆盖为自定义 HTTPS 地址），校验 HTTPS、语义化版本号及安装包 SHA-256，随后向 `StateOfMe.Worker.exe` 发送 `engine.shutdown`、静默启动安装程序并退出 `StateOfMe.exe`。

## 4. Android 正式签名与 R8 缩包

- `clients/flutter/android/app/build.gradle.kts` 与 `clients/android/build.gradle.kts` 在 `release` 构建类型中均已启用：
  - `isMinifyEnabled = true`
  - `isShrinkResources = true`
  - 配合各自的 `proguard-rules.pro` 保留 `io.github.stateofme.**`（服务、采集器、桥接与 Java 模型类）及 Flutter 引擎必要类。
- 签名密钥与口令**绝不提交至 Git**，全部通过环境变量读取：
  - `SOM_ANDROID_KEYSTORE_PATH`
  - `SOM_ANDROID_KEYSTORE_PASSWORD`
  - `SOM_ANDROID_KEY_ALIAS`
  - `SOM_ANDROID_KEY_PASSWORD`
- **发布防呆门禁**：
  - `.github/workflows/release.yml` 要求配置仓库 Secrets：`SOM_ANDROID_KEYSTORE_BASE64`、`SOM_ANDROID_KEYSTORE_PASSWORD`、`SOM_ANDROID_KEY_ALIAS`、`SOM_ANDROID_KEY_PASSWORD`，并在构建前校验缺失即失败。
  - 当设置 `SOM_REQUIRE_RELEASE_SIGNING=1`，或在 `CI=true` 下执行任何 Android Release 构建任务时，Gradle 会立即抛出 `GradleException` 终止构建，防止 debug 签名包被误发布。
  - 本地开发者未设置 `CI` 与 `SOM_REQUIRE_RELEASE_SIGNING` 时，本地 `release` 构建安全回退至 `debug` 签名，便于本地验证 R8 缩包与混淆。
