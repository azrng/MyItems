---
doc_id: CON-UPDATE-001
doc_type: contract
module: app
feature: check-update
status: draft
last_updated: 2026-10-17
related:
  - ../../requirements/app/check-update.md
  - ../../design/app/check-update.md
---

# GitHub Release 查询契约（CON-UPDATE-001）

## 契约定位
GitHub REST `GET /repos/{owner}/{repo}/releases/latest` 的**消费方契约**：只约定本 App 依赖的响应字段与解析规则。响应结构由 GitHub API 决定，本契约不复制完整响应，仅记录消费字段清单。GitHub REST 版本当前为 `2022-11-28`。

## 请求
| 项 | 值 |
|---|---|
| URL | `https://api.github.com/repos/azrng/MyItems/releases/latest` |
| 方法 | GET |
| Header | `Accept: application/vnd.github+json`（无认证，公开仓库） |
| 超时 | 10 秒 |
| 成功 | 200 + JSON body |

## 消费字段（响应 JSON）
| 字段 | 类型 | 用途 |
|---|---|---|
| `tag_name` | string | 提取最新版本号 |
| `html_url` | string | 浏览器打开的 Release 页 |
| `assets[]` | array | 找 `.apk` 资产（`browser_download_url`），缺失不阻断 |
| `draft` / `prerelease` | bool | /releases/latest 端点天然只回正式版，字段仅断言用，不参与逻辑 |
| 其余字段 | — | 忽略 |

## 解析规则
1. `tag_name` 形如 `v2.0.7-build-20260515-085112-11d0d3b` 或旧格式 `v1.1.0-build-…`：取 `v` 后到首个 `-` 前的 semver 三段作为版本号。
2. semver 三段 → 单调整数（`x*10000 + y*100 + z`，与 `Changelog._parse` 同口径）：`z`<100、`y`<100；CI 的 patch 位是 run number，理论上可超 99——超限时按文档说明回退比较 tag 字符串。
3. 比较仅用 semver 三段，忽略 build 时间戳与 sha。

## 状态码分支
| 状态 | App 行为 |
|---|---|
| 200 | 解析并比较 |
| 404（无 Release） | 「检查失败」（首次发布前属预期，提示检查失败而非已是最新） |
| 403/429（限流） | 「检查失败，稍后再试」 |
| 网络错误 / 超时 | 「检查失败，稍后再试」 |

## 变更记录
- 2026-10-17：初稿（随 DES-UPDATE-001 落地，实现合入后代码为最终事实来源，本契约标记 superseded）。
