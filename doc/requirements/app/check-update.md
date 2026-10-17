---
doc_id: REQ-UPDATE-001
doc_type: requirement
module: app
feature: check-update
status: approved
last_updated: 2026-10-17
related:
  - ../design/app/check-update.md
  - ../contracts/app/check-update.md
---

# 检查更新（REQ-UPDATE-001）

## 项目背景
暖仓不上架商店，APK 经 GitHub Release 分发（CI 推送 flutter 分支自动打包发布）。用户需手动发现新版本，缺检查更新入口。

## 目标与范围
- 「关于我们」页提供「检查更新」入口：手动触发，查询 GitHub 最新 Release，与当前版本比较后跳浏览器下载 APK，用户手动安装。
- 范围内：手动检查更新、浏览器下载跳转。
- 范围外：App 内下载 APK / 自动安装、启动自动检查、推送、更新日志展示（已有独立功能）。

## 用户角色
个人/家庭自用用户（个人分发场景）。

## 页面 / 模块清单
- 关于我们页（lib/features/about/about_page.dart）：检查更新卡片。

## 核心业务流程
1. 用户在关于页点击「检查更新」→ 查询 GitHub 最新 Release → 与当前版本比较：
   - 有新版：跳转浏览器打开 Release 页，用户手动下载 APK 安装。
   - 已是最新：提示已是最新。
2. 检查中禁重复触发；查不到或网络失败给出用户可读提示。
3. 同一次会话内已检查过且无新版时，重复点击直接提示已是最新，不再重复请求。

## 关键业务对象及字段含义
- 当前版本：安装包版本（pubspec `version:`，经 package_info_plus 读取）。
- 最新版本：GitHub 最新正式 Release 的版本号（tag `v<x.y.z>` 前缀），取 `x.y.z` 作比较基线。

## 权限与可见范围
- 所有用户可见，无角色区分。
- 需要 INTERNET 权限（已声明）。
- Android 11+ 需声明 https intent（queries），否则 launchUrl 静默失败。

## 边界场景与异常
- 无网络 / 请求超时 / 非 200：提示「检查失败，稍后再试」。
- Release 无 APK 资产：不阻断，仍跳 Release 页（用户可看说明）。
- tag 不含 `v` 前缀 + semver 三段版本号：提示检查失败（数据异常）。
- tag 与当前版本相等或更低：提示已是最新。

## 错误处理
- 所有失败收敛为用户可读文案，不暴露原始异常。

## 非功能要求
- 接口无需认证（公开仓库）；请求 10 秒超时；同一会话结果缓存。
- 发布版本号由 CI（VERSION 文件 + run number）管理，App 端只读不写。

## 面向用户的验收标准
- 关于页可见「检查更新」入口，点击后按三种结果反馈：可更新 / 已最新 / 检查失败。
- 可更新时打开系统浏览器到 Release 下载页，用户手动下载 APK 安装。
- 断网点击：提示检查失败，App 不崩溃。

## 待确认项
- 无（版本基线已确认统一到 2.0 线：VERSION→2.0.0，CI 产 2.0.<run_number>，changelog 键 2.0.0）。
