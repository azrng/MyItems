---
doc_id: DES-UPDATE-001
doc_type: design
module: app
feature: check-update
status: approved
last_updated: 2026-10-17
related:
  - ../../requirements/app/check-update.md
  - ../../contracts/app/check-update.md
---

# 检查更新（DES-UPDATE-001）

## 需求追溯
覆盖 REQ-UPDATE-001 全部范围。未覆盖项：无。

## 契约引用
CON-UPDATE-001：GitHub `/releases/latest` 消费契约，本文实现仅消费 `tag_name` / `html_url` / `assets[]`。

## 技术设计

### 模块职责与数据流

```
AboutPage（检查更新卡）
    │ tap
    ▼
UpdateController（Riverpod Notifier，lib/providers/update_provider.dart）
    │ checkForUpdate()
    ▼
UpdateService（lib/data/services/update_service.dart）
    │ GET /releases/latest（dart:io HttpClient，与 WebDavClient 同模式）
    ▼
GitHub API ──► UpdateCheckResult { latestVersion, releaseUrl, hasUpdate }
    │
    ▼
url_launcher launchUrl(releaseUrl, externalApplication) → 系统浏览器
```

- **UpdateService**（`lib/data/services/update_service.dart`，一个文件一个主对象）：纯 Dart，无 Flutter 依赖。`fetchLatest()` 走 HttpClient（10s 超时、`Accept: application/vnd.github+json`）；tag 解析 `parseTagVersion`、版本比较 `compareVersions`、JSON 解析 `parseReleaseJson` 均为公开静态纯函数，便于单测。结果用项目统一 `Result<T>` 包装，失败 message 直接面向用户。
- **UpdateController**（`lib/providers/update_provider.dart`）：`Notifier<UpdateCheckState>`。状态：`idle → checking → upToDate | failed(文案) | available(版本+URL)`。会话内缓存：`upToDate` 后重复触发直接短路返回（REQ 流程 3）；`available` 保持卡片显示跳转按钮。
- **AboutPage**：`StatelessWidget` → `ConsumerStatefulWidget`，检查卡置于版本号下方，用 `scheme.surfaceContainerLowest` + `outlineVariant` 边框（与联系邮箱卡同款式）。状态驱动文案：检查中 spinner、已最新静态文案、失败提示 + 可重试、可更新高亮按钮。
- **依赖注入**：`updateServiceProvider`（`core_providers.dart` 惯例是就近放 services Provider；此处服务自带默认构造，Provider 放 `update_provider.dart`，不散落静态实例）。
- **版本事实源**：当前版本 `PackageInfo.fromPlatform()`（CI 以 `--build-name` 注入 pubspec 版本，App 只读）。

### 技术决策与依赖边界
- **不用 `http`/`dio` 包**：项目既有网络封装是 `dart:io HttpClient`（WebDavClient），复用同模式，零新依赖。
- **`url_launcher` ^6.3.0**：唯一新增运行时依赖（平台实现已被 share_plus 传递引入，锁定文件无波动）；跳 `externalApplication` 模式确保走独立浏览器而非 App 内 WebView。
- **不加 CONNECTIVITY 检测**：检查是低频手动动作，失败文案即够（application-AGENTS「网络状态变化提示」针对长连接/自动同步场景，不适用）。
- **不启动自动检查**：REQ 范围外；后续需要时在 `_bootstrap` 挂钩即可，本期不做。
- **JSON 解析手写映射**（`jsonDecode` + 字段取值），不引入 json_serializable（对齐 §6.1 技术栈约定：对外 JSON 手动映射）。

### 版本基线（本次一并统一）
- `VERSION`：1.1.2 → **2.0.0**（CI 产 `2.0.<run_number>`）。
- `Changelog.entries` 键：`2.1.0` → **2.0.0**（与 pubspec `2.0.0+1` 对齐，否则本次改版日志永远不弹）。
- `pubspec.yaml` `version: 2.0.0+1` 不动（已是 2.0 线）。

## 界面原型（ASCII）

```
关于我们页（新增检查更新卡，位于版本号胶囊下方）
┌──────────────────────────────────┐
│            🧺                    │
│       暖仓 WarmPantry            │
│    v2.0.0 · Build 1             │
│    [🧺 把日子过得清清楚楚]        │
│                                  │
│ ┌──────────────────────────────┐ │
│ │ 🔄 检查更新        立即检查 › │ │  ← idle
│ └──────────────────────────────┘ │
│  简介 blurb …                    │
│ ┌──────────────────────────────┐ │
│ │ 💬 联系我们       邮件反馈    │ │
│ └──────────────────────────────┘ │
└──────────────────────────────────┘

检查更新卡四态：
idle:      [🔄 检查更新]  [立即检查 ›]
checking:  [⏳ 正在检查…]  (spinner，禁点)
upToDate:  [✅ 已是最新版本]
failed:    [⚠️ 检查失败，请稍后再试]  [重试 ›]
available: [🎉 发现新版本 2.1.0]  [去下载 ›]  ← 高亮（primaryContainer）
```

## 交互与异常

### 操作流程
1. 点击「立即检查」→ `checking`（按钮转圈、禁重复点击）→ 结果态。
2. `available`：点「去下载」→ `launchUrl(releaseUrl, mode: externalApplication)`；launchUrl 返回 false 时 toast「无法打开浏览器」。
3. 失败态点「重试」重新走流程 1。

### 状态流转

```
idle ──tap──► checking ──┬─► upToDate（缓存，再点直接回此态）
                         ├─► failed ──tap 重试──► checking
                         └─► available ──去下载──► 浏览器（状态保持）
```

### 边界与错误处理
- 无网络 / 超时 / 非 200 / 404 / 限流：统一 `Result.failure`，UI 显示「检查失败，请稍后再试」，保留重试。
- tag 解析失败：同上（数据异常归检查失败）。
- Release 无 APK 资产：不阻断，跳 Release 页。
- Android 11+：`AndroidManifest.xml` 增加 `<queries><intent><data android:scheme="https"/></intent></queries>`，否则 `launchUrl` 静默失败（包可见性过滤）。
- Windows 调试：`launchUrl` 打开系统默认浏览器，行为一致可冒烟。

### 验证方式
- 单测（`test/update_service_test.dart`）：tag 解析（新旧格式/异常输入）、版本比较（相等/高低/跨位）、`parseReleaseJson`（正常/无 assets/坏 JSON）。
- 真链路：真实 GitHub API 返回 → `parseReleaseJson` → 与 `2.0.0` 比较 → 期望 `available`（线上 1.1.0 < 2.0.0 不成立……线上为 1.1.0，低于本机 2.0.0，期望 `upToDate`；本机低于线上时期望 `available`）。验证时以真实结果为准并记录。
- 冒烟：Windows 运行 App，关于页点「检查更新」，观察四态与浏览器跳转。

## 待确认项
- 无。
