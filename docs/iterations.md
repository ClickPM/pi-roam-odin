# `pi-roam-odin` 迭代执行计划（S1–S8）

> **状态**：计划已确认（2026-12-24），代码尚未动工。
> **基线**：HEAD `4f95257`，上游 `vendor/pi` 为 `v1.11.0`（`968e93846`）。
> **与其他文档的关系**：[`usability-roadmap.md`](usability-roadmap.md) 说明 M1–M4 要做到什么，[`design/gap-signoff-v1.11.md`](design/gap-signoff-v1.11.md) 说明 G1–G10 的设计要求，本文说明按什么顺序做、改哪些文件、怎么算完成。范围或顺序有冲突时以本文为准；协议字段以 [`protocol.md`](protocol.md) 为准。

---

## 1. 已确认的决定

| 编号 | 决定 | 落在哪个迭代 |
| :---: | :--- | :---: |
| **D1** | S1 撤下 Inbox 的原生 `Approve`，审批先走经典模式；S4 恢复 `question` 的原生作答 | S1、S4 |
| **D2** | MVP 只原生支持 `question`。`elevation`、`thing`、MCP `sign-in` 只展示详情，作答走经典模式深链。G4 的 P0 范围相应缩小，提权表单与 `Take back` 移到 S8+ | S4、S8+ |
| **D3** | Windows 的构建与测试在 S1 进入 CI；IME 与系统材质仍需真机验收 | S1、每个迭代 |
| **D4** | 放弃 1.10 兼容，`peerDependencies` 收紧到 `>=1.11.0 <1.12.0` | S3 |

**D4 的影响**：[`todo.md`](todo.md) 与 [`architecture.md`](architecture.md) 记载保留 1.10 是为了兼容 macOS 正式版内置的 `1.10.0` 运行时。收紧后，仍停留在该版本的 Pi 装不上本插件，重制版会停在经典模式。S1、S2 不依赖这项改动，所以放到 S3，动手前先确认正式版客户端内置的运行时版本（见 S3-0）。

---

## 2. 总览

| 迭代 | 目标 | 里程碑 | 依赖 | 涉及 G 项 |
| :---: | :--- | :---: | :---: | :--- |
| **S1** ⭐ | 止损 + 去伪：不再给 Agent 错误输入，不再显示假数据 | M1 | — | G2、G10（清理部分） |
| **S2** | 订阅管理器，接通其余 7 个 topic | M1 | S1 | G6（范围切换） |
| **S3** | 协议扩展：模型、压缩、改名、结构化 Inbox、排队 | M2 | S2 | G3、G4、G9（数据面） |
| **S4** | 控制面 UI：模型菜单、Inbox 作答、排队气泡 | M2 | S3 | G3、G4、G9（界面） |
| **S5** | 阅读体验：Markdown、选区、贴底滚动 | M3 | S2 | — |
| **S6** | 输入体验：多行 Composer、Dock | M3 | S2 | G3（Dock） |
| **S7** | Files / Changes、标签条 | **M3 = MVP** | S2 | G2、G8（Files 上行） |
| **S8+** | PTY、真检索、插件闭环、提权与分享 | M4 | S7 | G1、G5、G7，G2、G4、G6、G8、G9 余项 |

```mermaid
flowchart LR
    S1["S1 止损 + 去伪"] --> S2["S2 订阅接线"]
    S2 --> S3["S3 协议扩展"] --> S4["S4 控制面 UI"]
    S2 --> S5["S5 阅读体验"]
    S2 --> S6["S6 输入体验"]
    S2 --> S7["S7 Files / Changes"]
    S4 --> MVP(["MVP 验收"])
    S5 --> MVP
    S6 --> MVP
    S7 --> MVP
    MVP --> S8["S8+ 工程深度"]
```

---

## 3. 每个迭代都适用的规则

1. **零分叉**：`vendor/pi` 只读，后端能力只走 `plugin/` 与 `@earendil-works/pi-roam/v1/*`。
2. **零伪造**：没有数据就显示空态。没有接后端的功能显示经典模式卡片，不放点了没反应的按钮。成功提示只在收到 `result` 之后出现。
3. **协议先行**：新字段先写进 `protocol.md`，再改两端。`PROTOCOL_VERSION` 保持 `1`，只加可选字段。
4. **UI 改动先读规范**：[`design-system.md`](design-system.md) 与 `.agents/skills/odin-ui-craft/SKILL.md`。设计稿与令牌优先于后者。
5. **测试不得发明上游能力**：mock 对象上只能出现上游契约里有的方法；Odin 的 fixture 与插件实际发送的类型一致。
6. **空载零帧**：新增动画、计时与相对时间都不得让静态界面持续请求帧。

### 统一验证命令

```bash
bash scripts/check-zero-fork.sh
odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1
(cd plugin && npm run check && npm test)        # 需要 Node >= 26.15.1
make -C odin && (cd hosts/macos && swift test --manifest-cache none)  # 必须先重编静态库
```

```powershell
.\scripts\check-zero-fork.ps1
.\odin\build.ps1 -Test
dotnet run --project hosts\windows\PiRemastered.Tests -p:Platform=x64
```

> Windows 的三条命令本轮没有执行过，`dotnet run` 一条由 `PiRemastered.Tests.csproj` 推出，S1-D 落地时核对。
>
> `hosts/macos/Package.swift` 找不到 `odin/build/libpi_odin.a` 时会改用 C shim，找到旧库时会直接链接旧库。两种情况下 `swift test` 都可能全绿，却没有测到当前的 Odin 代码。SwiftPM 还会缓存这个判断，所以要带 `--manifest-cache none`。

### 当前基线

| 检查 | 结果（2026-12-24） |
| :--- | :--- |
| `check-zero-fork.sh` | 通过 |
| Odin 单测 | 18 / 18 |
| 插件 `npm run check` 与 `npm test` | 通过，25 / 25（Node 26.15.1） |
| macOS `swift test` | 63 / 63（链接当日重编的静态库） |
| Windows | 本轮未验证；`todo.md` 记载为 9 / 9 |

---

## 4. S1：止损 + 去伪

**为什么先做**：以下问题会让 Agent 收到错误输入，或让用户以为操作已经生效。

| 问题 | 位置 |
| :--- | :--- |
| 界面显示 `Steer`，实际发出 `mode:"chat"`，Agent 不运行 | `odin/src/proto/stream.odin:1424`、`odin/src/ui/shell.odin:1912` |
| Inbox 提交假选项的文字，插件对不上时静默选第一项 | `odin/src/ui/board_inbox.odin:299`、`plugin/stream.ts:3644` |
| 无障碍入口可以不带答案直接批准 | `odin/src/ui/shell.odin:1732` |
| `elevation` 与 `thing` 批准时发送 `{}`，不满足上游 schema；插件判断的 `pi.things.make` 在上游不存在 | `plugin/stream.ts:3668` |
| MCP `sign-in` 批准时发送 `{}` 会被接受，等于没登录就告诉 Agent 已处理 | `plugin/stream.ts:3644` |
| `inbox.undo` 必然失败，上游 `Request` 没有撤销方法 | `plugin/stream.ts:3240` |
| Plugins 页用示例 id 发出真实的开关与 Apply 调用 | `odin/src/ui/board_settings.odin:695`、`:763` |
| 插件发送毫秒数字，Odin 只认字符串，真实时间全部丢失 | `odin/src/proto/stream.odin:2177` |
| 界面跳转只改本地状态，或发出 `/~inbox` 这种上游不认识的地址 | `odin/src/ui/shell.odin:900`、`:1144`、`:1708`、`:1800` |

### S1-A 公共底座（先合并，其余各线以它为基线）

独占文件：`odin/src/proto/stream.odin`、`odin/src/engine.odin`、`odin/src/ui/shell.odin`、`odin/src/ui/widgets.odin`、`odin/src/engine_test.odin`、`odin/src/craft_test.odin`、`odin/tools/visual_review/main.odin`

- [ ] **A1 发送模式**：新增 `Send_Mode :: enum {Steer, Follow_Up, Chat}` 替换字符串；`build_call_transcript_send` 的 `mode` 去掉默认值，改为必传。
- [ ] **A2 新建会话**：`create_new_session` 传入选中的 `project_id`；没有选中项目时不带该字段。
- [ ] **A3 时间戳**：`updatedAt`、`createdAt`、`resolvedAt` 按毫秒整数解析，字段改为 `*_ms: i64`；界面显示绝对时间（当天 `HH:MM`，否则 `MM-DD`），避免相对时间定时刷新。
- [ ] **A4 路由**：
  - `classify_route` 识别 `~new/<ws>` 与以 `/settings` 结尾的 Settings 地址；
  - 新增 `open_in_classic(entry)`：先发 `navigate`，再发 `toggle`；
  - `odin/src/ui/` 里约 30 处直接写 `store.route_kind` 的跳转改走 `navigate_to_route`，地址见[附录 B](#附录-b经典模式地址)。
- [ ] **A5 延迟拒绝**：`Decline` 点击后先挂起 5 秒再发 `inbox.respond`，期间可撤销。到点唤醒用现有的 `wakeup` 消息。切到经典模式时立即发出；断线时标为"未发送"并允许重试。
- [ ] **A6 删除无答案的批准入口**：无障碍动作只保留 `Decline`，并走 A5 的同一条路径。
- [ ] **A7 清理 `shell.odin` 的假数据**：`shell_init` 里的模型、思考深度、文件名、项目名、`plugins_pending_count = 1`；Rail 的假 Things；Changes 标签的兜底计数 `"3"`。
- [ ] **A8 诚实性测试**：新增 `odin/src/honesty_test.odin`，用空 `Stream_Store` 遍历全部路由、Settings 分区、pane 与 Session Info 标签，断言绘制文本不含[附录 C](#附录-c诚实性测试的禁用文本) 的字符串。初始带一份按画板列出的豁免表，其他各线完成后删除自己的条目。
- [ ] **A9 fixture 纠正**：测试与 `visual_review` 的数据改用插件真实的字段类型。

### S1-B 插件

独占文件：`plugin/stream.ts`、`plugin/protocol.ts`、`plugin/test/**`、`docs/protocol.md`

- [ ] **B1 严格作答**：`buildApproveAnswer` 只处理 `Question`。有选项时 `note` 必须与某一项完全一致，否则返回 `invalid`；无选项时 `note` 不得为空。
- [ ] **B2 明确拒绝**：其余请求类型的 `approve` 返回 `unavailable`，消息说明需在经典模式处理。`reject` 对所有类型照常可用。
- [ ] **B3 弃用 `inbox.undo`**：始终返回 `unavailable`，删除 `undo` / `reopen` 探测与 `recentInboxResponses`，删除测试里伪造的 `undo` 方法，在 `protocol.md` 标为弃用。
- [ ] **B4 修正 Home 入口地址**：`BUILTIN_HOME_APPS` 的 `/inbox`、`/settings` 换成附录 B 的地址。
- [ ] **B5 跨端 fixture**：新增 `plugin/test/fixtures/*.json`，由插件测试断言与适配器输出一致，Odin 测试用 `#load` 读取同一份文件。先覆盖 `sessions.list`、`inbox.list`、`transcript.entries`。

### S1-C 画板清理（C1–C4 可由不同人并行）

- [ ] **C1 Inbox** — `board_inbox.odin`：删除假命令框、两套假选项、3 条假历史与假引用文案。详情区只展示真实标题与摘要，操作为 `Decline` 和"在经典模式中处理"。"Open conversation"选中对应会话。
- [ ] **C2 Home / Settings** — `board_home.odin`、`board_settings.odin`：
  - 删除假 Provider、假项目与分支、假计数、`Radius connected`、`Click`；
  - 未接数据的 Settings 分区换成经典模式卡片；
  - Plugins 页在 S2 接上真实列表之前不发任何开关或 Apply 调用；
  - Account 各分区改为对应内容，未实现的换成经典模式卡片。
- [ ] **C3 Coding** — `board_coding.odin`：
  - 删除 `Subagents · 2 running`、假引用条、强制插入的压缩标记、假 token 与费用、`CH 91%`、假 Diff 与评审线程、假文件树、假终端屏幕、假 Summary 与会话设置；
  - 删除"邀请链接已复制""已创建终端""已回复代码评审"等未发生的成功提示；
  - 隐藏没有实现的按钮；聊天的 `Copy` 写入剪贴板，`Quote` 插入 Composer。
- [ ] **C4 协作与菜单** — `board_collab.odin`、`menu.odin`、`titlebar.odin`、`panes.odin`：
  - Markdown、Canvas、HTML Widget 换成经典模式卡片；Session Info 显示空态；
  - 删除 `⌘K` 与下拉框里的假模型、项目、消息、文档，以及没有动作的菜单项。

### S1-D CI

独占文件：`.github/workflows/ci.yml`（可与 A 同时开始）

- [ ] 现有零分叉检查保持不变。
- [ ] Ubuntu：Node 26.15.1，运行 `npm run check` 与 `npm test`。
- [ ] macOS：Odin `dev-2026-12`，先 `make -C odin` 再 `swift test`。`Package.swift` 要求 macOS 26.2 以上，上游自己的 Mac 作业用 `xcode-27` 镜像，可用的 runner 标签动手时确认。
- [ ] Windows：Odin 单测、`odin\build.ps1`、宿主编译、`PiRemastered.Tests`。
- [ ] Odin 的 GPU 冒烟测试在没有显卡的 runner 上可能失败。若确需跳过，必须在日志里明确写出，不能静默通过。

### S1 完成标准

1. `honesty_test` 的豁免表为空并通过。
2. 真机：在已有会话发送消息，Agent 开始运行；切到 `Chat` 发送时不触发 Agent。
3. 真机：从 Home、Settings、Inbox、会话页分别按 `F5`，经典模式落在同一页。
4. 真机：点 `Decline` 后 5 秒内撤销，请求仍在等待；不撤销则在经典模式显示为已拒绝。
5. 界面与无障碍树里都没有能触发 `approve`、插件开关或 Apply 的入口。
6. 统一验证命令全绿，CI 三个平台均有结果。

---

## 5. S2：订阅管理器与 7 个 topic

**目标**：界面展示的内容全部来自真实订阅，切换与断线不残留。

| 线 | 文件 | 工作 |
| :---: | :--- | :--- |
| **S2-A 底座**（先合并） | 新增 `odin/src/subscriptions.odin`；`engine.odin`、`shell.odin`、`proto/stream.odin` | 由当前路由、会话、可见 pane、文件路径、Diff 路径与范围推导"应有订阅"，与已有订阅比对后统一 `sub` / `unsub`，替换 `engine.odin:483` 与 `shell.odin:1885` 的重复逻辑；`snap` 与 `ops` 核对 `subId`，过期的丢弃；带 `subId` 的 `error` 记为该 topic 的错误状态，不再弹成操作失败 |
| **S2-B 插件** | `plugin/protocol.ts`、`stream.ts`、`test/`、`docs/protocol.md` | `git.status` 与 `git.diff` 增加 `scope?: "uncommitted" \| "branch"`；`providers` 增加 `status: "signedIn" \| "signInAgain"`，`connected` 改为与它一致 |
| **S2-C Coding** | `board_coding.odin` | Changes、Files、Terminals 读 store；渲染全部 hunk；`files.read` 处理 `binary` 与 `size`；Tool 与 Thinking 按 `entry.id` 独立折叠；`Uncommitted / Branch` 切换 |
| **S2-D 其余画板** | `board_home.odin`、`board_settings.odin`、`board_collab.odin`、`menu.odin` | Home、Providers、Plugins、Session Info 读 store；Plugins 开关与 Apply 恢复，用真实 id 与真实待应用数 |

**数据语义**
- `scope` 缺省时保持现有行为，由 Odin 显式发送 `uncommitted`。上游 `Stack.revisions` 最新在前，未提交改动是 `kind: "working"` 的首项；没有改动时返回空列表，不回退到分支范围。
- `session.info` 的 `tokensUsed` 是累计用量，界面标为"累计"，不与 `tokensLimit` 相除。上下文用量环在 S3 有正确数据前保持隐藏。
- 终端只显示真实列表，屏幕区域是经典模式卡片。

**完成标准**
1. 新增 Odin 测试：连续切换 3 个会话、开关各 pane、断线重连后，未退订的订阅数与预期一致；旧会话迟到的 `snap` 不改变当前界面。
2. Changes 默认只含未提交改动，与 `git status` 一致；切到 `Branch` 后与经典模式一致。
3. 用真实项目打开 Files、Changes、Terminals、Session Info、Home、Plugins，内容与经典模式一致。
4. 停用再启用一个插件并 Apply，经典模式显示相同结果。
5. 统一验证命令全绿。

---

## 6. S3：协议扩展

**目标**：把 M2 需要的数据面一次定稿。只有 S3-1 合并后，插件与 Odin 两边才能并行。

- [ ] **S3-0 前置核对**
  - macOS 正式版客户端内置的运行时版本，用于执行 D4；
  - `othersCanSend` 对应的上游契约。尚未找到来源，找不到就不加该字段，`Chat` 入口保持现状。
- [ ] **S3-1 定稿 `docs/protocol.md`**（下表），同时修正 `hello` 示例里过期的 `1.10.x`。
- [ ] **S3-2 插件实现** — `plugin/protocol.ts`、`stream.ts`、`package.json`、`test/`。
- [ ] **S3-3 Odin 解析与请求构造** — `odin/src/proto/stream.odin` 与测试，读取同一份 fixture。

| 扩展 | 字段或参数（建议） | 上游来源 |
| :--- | :--- | :--- |
| `models.list`（topic） | `{ provider, name, providerName, models: [{ model, name, reasoning, contextWindow }] }[]` | `SessionModels.list` → `ProviderRows` |
| `session.set_model` | `{ session, provider, model, thinking }`，`thinking` 必填，取值 `off`…`max` 七级 | `AgentKind.setModel`、`ModelChoice` |
| `session.compact` | `{ session, instructions? }` | `AgentConversation.compact` |
| `sessions.rename` | `{ session, title }` | `Workspace` 的 `rename` 权限（`setName`） |
| `transcript.entries` 扩展 | `queued?: "steer" \| "follow-up"`、`item?: number`、`author?` | 上游 `pi.inbox` 队列、`inputAuthor` |
| `transcript.withdraw` | `{ session, item }` → `{ result: "withdrawn" \| "gone", text? }` | `AgentConversation.withdraw` |
| `inbox.list` 扩展 | `type`、`why?`、`place?`、`question?`、`choices?: string[]`、`expiresAt?`、`canAnswer`、`anchor?: { session, conversation, entry? }` | `RequestView`、`QuestionInput` |
| `inbox.list` 历史 | `outcome: "resolved" \| "declined" \| "expired" \| "closed"`、`closedWhy?`，保留旧 `decision` | `RequestOutcome` |
| `session.info` 扩展 | `contextTokens?`、`billing?: "subscription" \| "api-key"` | 见下 |
| `hello` 扩展 | `userName?` | 当前登录的 `principal` |

**说明**
- **审批没有命令、路径或 `once / session / always` 范围。** 上游的请求声明只有 `question`、`elevation`、`thing`、MCP `sign-in`，以及已停用的 `role`。`question` 的选项是 2–10 个字符串，服务端校验答案必须是其中之一，没有多选，也没有附加说明。
- **`contextTokens`**：上游没有直接给出该值，经典模式在页面端按已提交的条目推算（`plugins/transcript/conversation-figures.ts` 的 `contextOf`）。插件用同一算法，算不出时不发送该字段。这是一份复制逻辑，升级上游时要核对。
- **`billing`**：由 `ModelProvider.info.method`（`oauth` 或 API key）得出。
- **D4**：`peerDependencies` 改为 `>=1.11.0 <1.12.0`，删除 `COMPAT_P4_PREFIX`，并同步更新 `todo.md` 与 `architecture.md`。`P4_TARGET_RANGE` 目前是写死的常量，不反映实际运行版本，如果上游有公开的版本读取方式就换成真实值。

**完成标准**：两端测试读取同一组 fixture；每个新增 call 都有权限不足与参数错误的测试；对真实 Pi 逐个调用一次并在经典模式核对结果。

---

## 7. S4：控制面 UI

**目标**：切模型、回答提问、管理排队消息都不用切到经典模式。三条线可并行。

- [ ] **S4-A 模型** — `menu.odin`、`board_coding.odin` 底栏：模型与思考深度由 `models.list` 驱动；`reasoning` 为 `false` 时不显示思考深度；收到 `result` 后才更新选中态，失败时显示后端原因。加入 `Compact` 与重命名。
- [ ] **S4-B Inbox** — `board_inbox.odin`、`board_coding.odin` 的对话内卡片：
  - `question` 有选项时单选，无选项时用可输入中文的文本框；
  - 其他类型显示详情，按钮为"在经典模式中处理"，跳到该请求；
  - 五种状态：等待、已回答、已拒绝、已过期、已关闭；
  - `Open in session` 跳到 `anchor` 指向的消息。
- [ ] **S4-C 排队** — `board_coding.odin`：`Queued (steer)` 与 `Queued (follow-up)` 气泡；`Edit` 撤回并放回 Composer；`Cancel` 撤回；返回 `gone` 时提示已被取走。

**完成标准**
1. 切换模型后，经典模式显示相同模型，下一次运行确由新模型执行。
2. Agent 分别提出带选项和不带选项的问题，原生作答后 Agent 收到的文字与所选完全一致。
3. 运行中发送 follow-up 再撤回，Agent 收不到该消息。

---

## 8. S5–S7：MVP 体验

三个迭代在 S2 之后可并行，也可与 S3、S4 并行。共享文件的分工：

| 文件 | 归属 |
| :--- | :--- |
| `odin/src/ui/widgets.odin` | S6。S5 的选区写在新文件里 |
| `odin/src/ui/board_coding.odin` | 开工前拆成 `board_chat.odin`（S4、S5、S6）与 `board_review.odin`（S7），拆分单独合并，不带行为改动 |

### S5 阅读体验

文件：新增 `odin/src/ui/markdown.odin`、`odin/src/ui/selection.odin`；`board_chat.odin`

- [ ] 标题、段落、列表、引用、分隔线、围栏代码块；加粗、斜体、行内代码、链接。
- [ ] 代码块带语言标签与复制按钮；未闭合时按代码显示，不闪烁。
- [ ] 链接经 `host.open_external` 打开，只放行 `http`、`https`、`mailto`。该回调双端已实现，Odin 尚未调用过。
- [ ] 正文、代码与 Diff 支持拖选、双击选词、`Ctrl/Cmd+C`。
- [ ] 在底部时跟随新内容；上滚后停止跟随，显示"回到底部"。

**完成标准**：流式输出一段含未闭合代码块、嵌套列表与长链接的回复，布局不跳动；120 Hz 下帧耗时不超过 8.3 ms；输出结束后不再请求帧。

### S6 输入体验

文件：`odin/src/ime/composition.odin`、`widgets.odin`、`board_chat.odin`

- [ ] 硬换行与自动折行，高度在 `32–180 dp` 间变化，超出后内部滚动。
- [ ] 鼠标定位与拖选、上下方向键、剪切、撤销与重做。
- [ ] IME 候选框跟随当前行。
- [ ] Composer 悬浮 Dock 与渐隐（G3）。
- [ ] `@` 引用文件：先用已加载的 `files.tree`。

**完成标准**：中文 IME 在第 1 行、折行处与第 5 行输入，候选框位置正确，**macOS 与 Windows 真机各验一次**；粘贴 200 行文本不丢字符，可一次撤销。

### S7 Files / Changes 与标签条

文件：`board_review.odin`、`panes.odin`、`menu.odin`

- [ ] 目录懒加载、展开与折叠、面包屑返回、上行到可达边界（G8）。
- [ ] 二进制与过大文件显示说明；去掉 80 行上限。
- [ ] `Split` 并排布局；按提交筛选。
- [ ] 标签上限 `192 dp`、`+` 紧贴末标签、一层三段菜单（G2）。

**完成标准**：对含新增、删除、重命名与二进制文件的真实改动，与经典模式逐项一致。

### MVP 验收（M3）

S4–S7 全部合并后，在 macOS 与 Windows 真机上各完成一次连续 30 分钟的真实开发会话：多行中英文输入、阅读含代码的回复、复制代码、查看文件与 Diff、切换模型、回答一次提问。除终端与 D2 列出的审批类型外，不需要切回经典模式。

---

## 9. S8+：工程深度（M4）

按价值排序，每项单独立项，动工前补完整的范围与完成标准。

| 顺序 | 项目 | 要点 |
| :---: | :--- | :--- |
| 1 | **终端 PTY** | 走公开的 `v1/server/environments`：`reachMachine(...).terminals.attach`。上游页面用的 attach socket 不对插件公开。终端的 scope 与标签格式由插件复刻，升级上游时要核对。Odin 侧新增 `terminal_emu.odin` |
| 2 | **`⌘K` 真检索** | `v1/search` 的 `SessionSearch.search` |
| 3 | **提权（G4 余项）** | `elevation` 表单、期限选择、`session.elevations`、`Take back`（`SessionElevations`）。批准会授予 Admin，表单必须显示位置与期限 |
| 4 | **Changes 进阶（G6 余项）** | 提交区间、`Shift` 选择、真实评审评论（`Vcs`） |
| 5 | **Rail 与 Things（G1、G2 余项）** | `access`（`RowAccess`）、`session.things`、`things.create` |
| 6 | **设置闭环（G8、G9 余项）** | 枚举设置、插件更新、Radius、引导、`Create…` |
| 7 | **分享与登录设备（G7、G5）** | 登录链接等同凭据，不得写入日志。在此之前走经典模式 |

---

## 10. 风险

| 风险 | 应对 |
| :--- | :--- |
| 上游私有逻辑的复制品失效：终端标签格式、`contextOf` 算法 | 在代码处标明来源文件；每次升级上游时列为固定核对项 |
| `elevation`、`thing`、`sign-in` 的审批问题来自读代码，尚未对真实服务器复现 | S1-B 动手前先各触发一次，结果写进测试说明 |
| 附录 B 的地址由上游路由代码推出，尚未在真机上逐条打开 | S1-A4 逐条验证后更新附录 |
| Windows 只有 CI、没有真机时，IME 与材质问题会漏过 | S6 与 MVP 验收必须有真机结果，没有就不算完成 |
| S1 期间审批都要切到经典模式，操作变多 | 深链直接落到该请求；S4 恢复 `question` |

---

## 附录 A：G1–G10 归属

| 编号 | MVP（S1–S7） | S8+ |
| :---: | :--- | :--- |
| G1 | 清除假数据（S1） | Rail 新结构、`access` 标记 |
| G2 | 清除假 Things（S1）、标签条（S7） | `session.things`、`things.create` |
| G3 | 排队与撤回（S3、S4）、Dock（S6） | — |
| G4 | `question` 作答、五种状态、延迟撤销（S1、S3、S4） | 提权表单、`Take back`、`thing` 与 `sign-in` 表单 |
| G5 | — | 全部 |
| G6 | `Uncommitted / Branch`（S2）、按提交筛选（S7） | 提交区间、`Shift` 选择 |
| G7 | — | 全部 |
| G8 | Files 上行（S7） | 设置枚举、插件更新 |
| G9 | 模型列表、`billing`（S3、S4） | Radius、引导、`Create…` |
| G10 | 经典模式卡片（S1） | — |

## 附录 B：经典模式地址

规则来自 `vendor/pi/apps/roam/src/api/v1/web/route.ts` 与各应用的路由文件：`-` 之后的部分归应用所有；`/at/w/<id>` 是只带 id 的到达地址，页面会自行补全路径，不需要知道会话所属的项目。

| 目标 | 地址 |
| :--- | :--- |
| 会话 | `/at/w/<session>?app=pi.coding.app` |
| 会话中的某条消息 | `/at/w/<session>/-/~c/<conversation>/~entry/<n>?app=pi.coding.app` |
| Inbox | `/-/~inbox?app=pi.coding.app` |
| 某条请求 | `/-/~inbox/<request>?app=pi.coding.app` |
| 新建会话 | `/at/w/<root>/-/~new/<workspace>?app=pi.coding.app` |
| 会话或项目设置 | `/at/w/<workspace>/settings` |
| Home | `/?app=pi.home.app` |
| Plugins | `/?app=pi.chrome.plugins` |
| 个人设置 | 当前地址加 `modal=pi.chrome.me` |

## 附录 C：诚实性测试的禁用文本

空 `Stream_Store` 下，以下文本出现在任何画面都算失败：

`Click`、`Anthropic`、`OpenAI`、`Claude Opus`、`Claude Sonnet`、`Claude Haiku`、`claude-opus`、`GPT-5`、`feat/glass-menu`、`menu.odin`、`glass_blur`、`popup_reveal`、`Lin · `、`CH 91%`、`$0.42`、`$0.06`、`18.4K`、`2 running`、`2 个会话`、`10 things`、`思考了 12`、`Summary #3`、`Turn 7`、`Glass spec`、`Menu flow`、`Frame budget`、`odin test`、`visual_review`、`figma-local`、`sentry`

2026-12-24 的探针结果：8 个路由中有 6 个、10 个 pane 的全部画面命中，只有空的 Inbox 与经典模式回退页干净。Inbox 的假内容要有条目才会出现，所以 A8 还需要用一条真实类型的 `question` 与一条 `elevation` 各渲染一次。
