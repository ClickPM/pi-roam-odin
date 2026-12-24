# `v1.11.0` 设计缺口核销对照表（G1–G10）

> **范围**：设计稿从上游 `b525f59` 升级到正式 Release `v1.11.0`（`968e93846`）。
> **状态**：G1–G10 在设计稿与文档层面全部补齐。协议与原生实现尚未开始，见第 2、3 节。
> **查看方式**：打开 [`prototype/index.html`](./prototype/index.html)，用 `#board-1` 到 `#board-7` 直达画板。

## 1. 核销表

| 编号 | 级别 | 已补齐的内容 | 画板 | 文档 | 状态 |
| :---: | :---: | :--- | :---: | :--- | :---: |
| **G1** | P0 | `New` / `Search` 整行；底栏彩色 Pi 标志、折叠、Inbox（蓝点）、Things 三态、Settings；行尾 `Bolt` / `Lock` / `Group`；收起态顶排接标签条、图标分居两端；行菜单移除 `Copy link` | 01–07 | audit §1.1、§4.1；design-system §7.3 | 完成 |
| **G2** | P0 | 标签上限 `12rem`、`+` 紧贴末标签、未打开圆点、一层三段菜单、`New…` 新建表单并在当前分组打开 | 01、02、03、06、07 | audit §4.2；design-system §7.2、§7.3 | 完成 |
| **G3** | P0 | Composer 上方 `8 dp` 悬浮 Dock 与渐隐；排队气泡与 `Edit` / `Cancel`；收紧的 `AnswerFoot`；流式思考最多 5 行；单人会话不提供 `Chat`；窄 Composer 只留 Context 用量 | 01 | design-system §7.3；requirements 画板 01 | 完成 |
| **G4** | P0 | 对话卡片与 Inbox 详情共用表单和芯片；`Open in session`；临时提权的期限选择、批准、拒绝与 5 秒 Undo；`⚡` 浮层与 `Take back`；五种结束状态 | 01、04、06 | audit §1.1；requirements 画板 04 | 完成 |
| **G5** | P0 | `Your Settings` 新增 `Sign in another device`：一次性链接、`Copy`、可扫描的二维码、换新链接、其他方式；全部分区改为 `RowList` | 06 | audit §3.2；design-system §7.3 | 完成 |
| **G6** | P0 | 默认 `Uncommitted`；`Uncommitted / Branch` 切换；最新 5 条提交、`Show all`、`Shift` 选一段、文件树 | 01 | audit §4.2；requirements 画板 01 | 完成 |
| **G7** | P1 | Agent 网络提示；`Admin · elevated` 与 `Take back`；已用尽链接的成员与 `Revoke`；角色下拉；`Private` | 01、06 | audit §1.1、§5.3 | 完成 |
| **G8** | P1 | 会话与项目设置同一版面；`PickRow` 输出限制与默认搜索条数；MCP 状态点；Plugins 去掉 `‹ Home`、更新集中到 `Add and update`；Files 路径菜单直到 `/` | 01、06 | audit §1.1、§3.1、§4.2 | 完成 |
| **G9** | P1 | `Show me around` 常驻；引导卡片居中、`Back / Next` 固定高度；`Radius` 的 `Connection` / `Models`；登录等待态地址可点击；位置选择器 `Create …`；`Agent` / `Context` 保留英文；模型与 `(sub)` / `(payg)`；Model tools 默认开启 | 05、06、全局 | audit §1.1；requirements §3 | 完成 |
| **G10** | P2 | 标题栏无副标题；画板顶栏写明定位；Markdown / Canvas / HTML Widget 标注「经典 WebView」，Session Info 标注「原生」 | 全局、07 | README；requirements | 完成 |

### 与缺口报告不一致之处

以下几处报告与上游源码有出入，原型按源码处理：

1. **`Take back all`**：只在提权多于一个位置时出现（`session-elevated.tsx`：`mine.length > 1`）。默认的 `⚡ 1` 只有单项 `Take back`；在画板 04 批准第二条提权后变为 `⚡ 2`，此时出现 `Take back all`。
2. **`models` 工具没有独立开关**：上游只有「分类」与「生成图像」两个开关，任一开启时 `models` 随之可用。原型把它列为状态行。
3. **排队标记文案**：使用上游原文 `Queued (follow-up)` 与 `Queued (steer)`，不是报告中的 `Queued · Follow-up`。
4. **已解决请求的文案**：对话卡片把普通请求的 `resolved` 显示为 `Answered`，Inbox 列表中多人请求为 `Resolved`，角色与提权为 `Approved`。原型三者都有样本。

## 2. 需要同步给 `plugin/` 的数据面扩展

对照 `plugin/protocol.ts` 现有的 10 个 topic 与 12 个 call。字段与名称为建议，定稿以 `docs/protocol.md` 为准。

| 缺口 | 现状 | 建议扩展 |
| :---: | :--- | :--- |
| G1 | `SessionRow` 没有访问信息 | 增加 `access: { private, count, elevated }`（对应上游 `RowAccess`），以及会话内 Things 的摘要 |
| G2 | 没有会话 Things 的 topic | 新增 `session.things`（id、kind、名称、是否内容类）与 call `things.create` |
| G3 | `TranscriptEntry` 无排队态，`transcript.send` 已有 `mode` | 条目增加 `queued: "steer" \| "follow-up"`；新增 `transcript.withdraw`（返回原文以便编辑）；会话增加 `othersCanSend`，用于决定是否提供 `Chat` |
| G4 | `InboxItem` 只有标题与摘要；历史只有 `approved` / `rejected` | 增加请求类型、位置、选项、对话锚点与完整结果状态；`inbox.respond` 增加答案与提权期限；新增 `session.elevations` 与 `elevations.take_back` |
| G5 | 无 | 新增 `sign_in.link_device`（返回地址与到期时间）；二维码在原生端生成。链接等同登录凭据，不得写入日志 |
| G6 | `GitStatusSnap` 不区分未提交与分支；`GitDiffSnap` 已有 `commits` | 订阅参数增加 `scope: "uncommitted" \| "branch"` 与提交区间；文件列表按范围返回 |
| G7 | 无 | 新增 `share.overview`（成员、角色、提权、链接、网络提示）与改角色、建链接、撤销链接的 call |
| G8 | `files.tree` 已有 `path`；设置只有开关 | 允许上行到 `/` 并返回可达边界；设置增加枚举值的读写；新增 `plugins.check_updates` 与 `plugins.update` |
| G9 | `SessionInfoOverview` 只有 `costUsd` | 增加 `billing: "sub" \| "payg"`；模型列表 topic（`todo.md` M2 已列）；位置选择的目录查询与创建 |

## 3. 需要同步给 `odin/src/ui/` 的原生实现

| 文件 | 工作 |
| :--- | :--- |
| `shell.odin`、`titlebar.odin` | Rail 新结构、收起态与标签条同排、macOS 窗控让位；标题栏去副标题 |
| `icons.odin` | `Bolt`、`Lock`、1 / 2 / 3 层 Things、`folder-plus`、彩色 Pi 标志 |
| `panes.odin`、`menu.odin` | 标签上限 `192 dp`、`+` 圆点、一层三段菜单；右键菜单第三项改为 `Move to ▸` |
| `board_coding.odin` | 悬浮 Dock 与渐隐遮罩、提权浮层、排队气泡、请求卡片、5 行思考、`Uncommitted / Branch`、提交区间选择、Files 路径菜单 |
| `board_inbox.odin` | `RequestSheet` 布局、提权表单与期限选择、五种状态芯片、对话内卡片 |
| `board_home.odin` | 位置选择器的 `Create …`、登录等待态、引导卡片与固定操作条 |
| `board_settings.odin` | `RowList` / `PickRow` 组件、`Sign in another device`（含二维码绘制）、Share 弹窗、Plugins 分组 |
| `theme.odin` | 可选：读取 `component_metrics_v1_11`；L1 次级文字使用加强色。现有解析只读 `palettes`，新增键不影响它 |
| `board_inbox.odin`、`menu.odin` | 硬编码示例数据中的会话名仍带 `b525f59`，随 M1 清理假数据时移除 |

> **2026-12-24 增补：Windows 外壳。** 画布新增 33 张 Windows 画板与 `CaptionButtons` 组件，macOS 画板内容不变。G1–G10 的结论同时适用于两套外壳，度量见 [`design-system.md` §7.4](../design-system.md#74-windows-外壳)，现有代码的差异清单与任务见 [`iterations.md` §9](../iterations.md#9-sd设计对齐)。

## 4. 验收记录

- **零分叉**：`bash scripts/check-zero-fork.sh` 通过，`vendor/pi` 停在 `968e93846`，无改动。
- **原型**：单文件、无外部请求、无控制台报错。7 张画板的全部状态在 4 套主题下，以「Mica + macOS」和「Acrylic + Windows + 字号 1:1 dp」两组设置各检查一遍，未发现文字溢出。
- **对比度**：主要画板在 4 套主题 × Mica / Acrylic 下按渲染结果取样，正文与次级文字不低于 `4.5:1`（代码区、禁用项与白板内容不在取样范围）。
- **未做**：`screenshots/` 仍是 `b525f59` 的实景图，没有重拍；未在真实 Windows 或 macOS 系统材质上复测。
