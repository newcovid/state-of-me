# State of Me

自托管的个人实时状态发布工具。免 Root Android + Windows → 独立 HTTP API → 网页 / AstrBot。

**客户端 0.18.1 / 服务端 0.18.1**：单一契约源（`spec/`）、模块化 FastAPI + SQLite + SSE 实时推送、Vite + TypeScript 统一蓝灰网页与 Halo 挂件、AstrBot AI 上下文 FlClash 图卡、Flutter 统一 UI 壳（Windows + Android 原生采集引擎）、Windows InnoSetup 安装包与自动更新，以及 Android 正式签名与 R8 缩包发布流水线。

## 能力

- Android 8+：通知访问授权后读取标准 MediaSession 的歌曲、歌手、播放/暂停及进度；可选 UsageStats 分享按名称多选的前台应用，支持白名单、黑名单与关闭。常驻通知、一键暂停，不读取通知正文，不要求 Root、LSPosed 或词幕。
- 歌词：授权音乐目录，在本机索引 MP3/FLAC/M4A 的内嵌歌词，按曲名、歌手、专辑与时长严格匹配。同步标签发送当前句及最多 16 行、未来 60 秒的歌词窗口，读者需单独获得窗口权限；纯文本不猜进度。不访问 Poweramp 私有数据库。
- Windows：Flutter 桌面 UI 壳（`clients/flutter/`）通过 JSON-RPC 桥接无头 C# 采集引擎（`clients/windows-core/` + `clients/windows-worker/`），提供托盘、应用名称多选过滤、标准媒体与目录歌词、电源/空闲/网络/音量/资源，以及可选 WhatPulse 统计；事件合并与 20 秒保活；通过 InnoSetup 安装包（`deploy/windows/state-of-me.iss`）分发并支持 HTTPS + SHA-256 自动更新。详见[桌面端说明](clients/windows/README.md)与[Windows 0.10 说明](docs/DESKTOP-0.10.md)。
- FastAPI + SQLite：按受众投影、重放/乱序保护、隐身、反代感知限流、TTL 过期与 SSE 实时推送（轮询自动回退）。Android 播放事件触发更新并保留心跳；网页实时订阅并在无活跃媒体时停止空转动画。AstrBot 保持自然语言上下文识别（不新增斜杠指令），由 AI 自主决定附带严格受众裁剪的 FlClash 图卡或优雅回退纯文本。
- Android 使用统计：屏幕交互／解锁使用时长、解锁次数、应用排行、7／30 天趋势；系统低频补算与独立私有历史接口，群查询与公开卡片分别按汇总、应用排行、小时分布授权。详见 [统计口径与部署](docs/ANDROID-USAGE-0.14.md)。

## 多用户账号

手机和电脑直接在原生客户端注册或登录，自动登记本机，无需网页配对或手填密钥。客户端和网页管理同一账号下的设备与分享范围；账号会话与采集凭据分离。QQ 验证以真实群消息发送者为准，由本人在客户端或网页确认后，为每个群选择字段并保存。公开卡片另选字段，默认全部关闭；媒体、应用、设备状态、诊断与历史统计均可按需公开。见 [0.15 多用户与部署架构](docs/MULTIUSER-0.15.md)。

## 客户端布局

双端采用 Flutter 统一 UI 壳（`clients/flutter/`）复刻 FlClash Material 3 视觉风格（浅色 / 深色 / Pure Black 三态主题、Bento 仪表盘、自适应导航栏），保留并桥接原生 Java（`:collector`）与 C#（`StateOfMe.Worker`）采集引擎，统一为概览、采集、分享、设置四页。保存采集设置与开始同步分开。详见 [0.16 布局计划与验收](docs/CLIENT-UX-0.16-PLAN.md)。

## 开始

[下载 Android / Windows / 插件发布包](https://github.com/newcovid/state-of-me/releases)；已有服务只需安装客户端并连接账号。自行搭建与发布流水线请参见 [安装与测试](docs/QUICKSTART.md) 与 [发布、安装包与签名指南](docs/RELEASE.md)。

[0.15 账号与分享](docs/MULTIUSER-0.15.md) · [安装与测试](docs/QUICKSTART.md) · [发布与签名](docs/RELEASE.md) · [隐私和限制](docs/PRIVACY.md) · [通用性审查](docs/GENERALITY.md) · [歌词窗口协议](docs/PLAYBACK-API.md)

```powershell
# 服务端与契约测试
python -m pip install -r server/requirements.txt httpx
python -m unittest server.test_app server.test_accounts server.test_bootstrap server.test_usage server.test_sse server.test_rate_limit -v
python scripts/check_versions.py
python scripts/check_contracts.py

# Web 与 Halo 挂件构建
cd web && npm ci && npm run check && npm run build

# Windows .NET 引擎与测试
dotnet build clients/windows-core -c Release
dotnet build clients/windows-worker -c Release
dotnet run --project tests/windows -c Release

# Android Gradle 采集库单元测试与构建（JDK 21 + Android SDK platform 37.0 / build-tools 37.0.0）
./clients/android/gradlew -p clients/android :collector:testDebugUnitTest :collector:lintDebug assembleDebug

# Flutter 统一客户端测试（clients/flutter）
flutter test
```

Android 采集模块位于 `clients/android/collector/`（Java 采集器 + Kotlin 桥接与 JUnit 4 单元测试），Flutter 应用通过 `project(":collector")` 集成并启用 R8 代码/资源缩包优化与环境变量注入式正式签名（CI/发布模式缺少签名密钥时自动快速失败）。详见[组件与构建说明](docs/ANDROID-UI.md)与[发布指南](docs/RELEASE.md)。

Android 0.9.1 使用事件更新、状态去重与 20 秒保活，并支持失败退避、增量应用查询和歌词窗口提前补充。详见[同步策略与验证](docs/ANDROID-SYNC-0.9.1.md)。

桌面端后续开发范围、采集能力矩阵和分阶段验收见[桌面端开发规划](docs/DESKTOP-PLAN.md)。已实现范围与体验入口见 [0.10 桌面端说明](docs/DESKTOP-0.10.md)。

API：`POST /v1/events`、登录后可读的 `GET /v1/accounts/status` & `GET /v1/accounts/stream`、按群授权的 `GET /v1/bot/status/{qq}`、默认关闭的 `GET /v1/public/users/{name}` & `GET /v1/public/users/{name}/stream`。机器人和博客都是适配器；机器人停机不影响采集和网页。

MIT License。贡献请附复现步骤和设备版本，不提交令牌、聊天记录、真实活动或私有配置。

Halo 常驻公开组件：[接入说明](integrations/halo/README.md) · [0.15 全字段卡片说明](docs/PUBLIC-WIDGET-0.15.md)。
