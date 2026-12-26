# `pi-roam-odin` 迭代执行计划（S1–S8 与 SD）

> **状态**：S1-A（`8f68c2b`）、S1-B（`f1306b0`）、S1-C（`42a6c1a`）、S1-D（`5bb8cb7`）、S2-A（`fd41535`）、S2-B（`ea5f305`）、S2-C（`5525dc0`）、S2-D（`438a358`）、S2 收尾（N1–N8）、S3-2（`df6c1e5`）、S3-3（`a0823f5`）、S3 收尾（`e69cd87`）、S4-A（`c467f6d`）、S4-B（`fc1708f`）、S4-C（`d52b2b1`）、S4 收尾（`7eea7fc`、`579272a`）、S5-A（`8a30f39`）、S5-B（`6dd3ec8`）、S5-C（`d8f7b6d`）、S5-D（`43fd6f2`）、S5 收尾（`69c620e`）、S6-A（`0b28c08`）、S6-B（`1a2fe59`）、S6-C（`81dd465`）、S6 收尾（`bf7be67`、`e8b3994`）、S7-A（`78c053d`）、S7-B（`8b15080`）、S7-C（`30b7659`）、S7 收尾（`34fd0f9`、`bb40d50`）、SD-A（`a4db0dd`）、SD-B（`5de8950`）、SD-C（`cc04a81`）、SD-D（`7e60a6b`）与 SD-E（`c2f2845`）的代码已完成。S1–S7 与 SD 仅差真机验收，S6 的中文输入法必须在 macOS 与 Windows 真机上各验一次，S7 要在真机上拿同一批改动与经典模式逐项对照。SD 要在 Windows 真机上验字体、标题栏与两个切换键。下一步是真机验收，S8+ 尚未开始。
> **基线**：代码基于 `c2f2845`，设计稿共 121 张画板（`cd77e4c` 之后新增 Preferences 的两张），上游 `vendor/pi` 为 `v1.11.0`（`968e93846`）。
> **与其他文档的关系**：[`usability-roadmap.md`](usability-roadmap.md) 说明 M1–M4 要做到什么，[`design/gap-signoff-v1.11.md`](design/gap-signoff-v1.11.md) 说明 G1–G10 的设计要求，本文说明按什么顺序做、改哪些文件、怎么算完成。范围或顺序有冲突时以本文为准；协议字段以 [`protocol.md`](protocol.md) 为准。

---

## 1. 已确认的决定

| 编号 | 决定 | 落在哪个迭代 |
| :---: | :--- | :---: |
| **D1** | S1 撤下 Inbox 的原生 `Approve`，审批先走经典模式；S4 恢复 `question` 的原生作答 | S1、S4 |
| **D2** | MVP 只原生支持 `question`。`elevation`、`thing`、MCP `sign-in` 只展示详情，作答走经典模式深链。G4 的 P0 范围相应缩小，提权表单与 `Take back` 移到 S8+ | S4、S8+ |
| **D3** | Windows 的构建与测试在 S1 进入 CI；IME 与系统材质仍需真机验收 | S1、每个迭代 |
| **D4** | 最低版本保留 1.10，`peerDependencies` 继续是 `>=1.10.0 <1.12.0`（2026-12-24 确认，取代原来收紧到 1.11 的计划） | 每个迭代都在 1.10.0 的包上跑一遍插件测试 |
| **D5** | 界面一律以最新设计稿为准，已实现的代码向设计稿对齐。Windows 增加 `Ctrl+Alt+G` 切换重制与经典 | SD，其余画板随各迭代 |
| **D6** | 界面支持简体中文与英文，在 Your Settings → Preferences 切换，默认跟随系统语言。文字统一放在 [`i18n-tokens.json`](i18n-tokens.json) | S1（底座与改用键）、S2（设置入口与同步） |

**D4 为什么保留 1.10**：官方 macOS 客户端内置的运行时仍是 1.10.0（见 [`todo.md`](todo.md) 与 [`architecture.md`](architecture.md)），收紧后用它的人装不上本插件，重制版会停在经典模式。现有插件在 1.10.0 上能通过类型检查与全部测试，保留的代价只有 `COMPAT_P4_PREFIX` 与多跑一遍测试。

**D5 的边界**
- 对齐的是布局、控件、度量、快捷键与交互。画板里的会话、模型、费用等是示例内容，不能写进代码，仍按 §3 第 2 条处理。
- 稿子里有、后端还没接的控件先不显示，等对应迭代接上数据后再出现。
- 依据的先后：[`design/canvas/`](design/canvas/README.md) 的画板，其次[原型](design/prototype/index.html)（画布上是静态画面的交互看原型），再次 [`design-system.md`](design-system.md)。Windows 外壳只看画布，原型的 Windows 模式没有跟进。
- D2 不变：提权、分享等画板仍是目标，只是排在 S8+。

**D6 的边界**
- 语言选择不另存一份，读写上游的个人偏好 `pi.chrome.language`（`null` 为跟随系统，另有 `zh-Hans`、`en`），所以两套界面的语言始终一致。插件通过公开契约 `@earendil-works/pi-roam/v1/preferences` 的 `MyPreferences` 读写。
- 用户在经典模式选了其他语言时，重制版显示英文，不改写该值。
- 只翻译界面自己的文字。会话、消息、请求标题、插件名等后端内容原样显示。
- 中文术语以上游 `translations` 插件的 `zh-Hans/GLOSSARY.md` 为准。画板里的中英混排只是示意，以 `i18n-tokens.json` 为准。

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
| **S7** | Files / Changes | **M3 = MVP** | S2 | G8（Files 上行） |
| **SD** | 设计对齐：Windows 外壳、快捷键、标题栏、标签条、侧栏 | **M3 = MVP** | S2-A | G1（结构）、G2（标签条与 `+` 菜单） |
| **S8+** | PTY、真检索、插件闭环、提权与分享 | M4 | MVP | G1、G5、G7，G2、G4、G6、G8、G9 余项 |

```mermaid
flowchart LR
    S1["S1 止损 + 去伪"] --> S2["S2 订阅接线"]
    S2 --> S3["S3 协议扩展"] --> S4["S4 控制面 UI"]
    S2 --> S5["S5 阅读体验"]
    S2 --> S6["S6 输入体验"]
    S2 --> S7["S7 Files / Changes"]
    S2 --> SD["SD 设计对齐"]
    S4 --> MVP(["MVP 验收"])
    S5 --> MVP
    S6 --> MVP
    S7 --> MVP
    SD --> MVP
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
7. **改到哪块画板，就对齐哪块**：按[附录 D](#附录-d画板与代码对照) 打开对应设计稿逐项对照，macOS 与 Windows 两套外壳都要看。暂时对不上的写明原因，不留默认的旧样式。
8. **界面文字走键**：新增或改到的界面文字与无障碍标签先写进 [`i18n-tokens.json`](i18n-tokens.json) 的两种语言，代码只引用键。两种语言都要看截图，确认没有截断或错位。

### 统一验证命令

```bash
bash scripts/check-zero-fork.sh
odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1
odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1 -define:PI_ODIN_DEFAULT_PLATFORM=windows
bash scripts/check-windows-target.sh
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

| 检查 | 结果（2026-12-25，SD-E `c2f2845`） |
| :--- | :--- |
| `check-zero-fork.sh` 与 `git diff --check` | 通过（`vendor/pi` 干净，C11/C++20 头文件校验通过） |
| Odin 单测 | 295 / 295，`honesty_test` 两张豁免表为空，零泄漏；本地时区、`TZ=UTC` 与默认平台设为 Windows 三遍均通过 |
| 插件 `npm run check` 与 `npm test` | 全部通过，含 `pi-roam plugin check .`（0 findings）；`npm test` 74 / 74（62 项服务端 + 12 项页面，含真实 Pi 测试，零引用泄漏），用 Node 26.15.1 运行 |
| macOS `swift test` | 65 / 65（13 suites，链接当日重编的静态库） |
| `visual-review` | 296 / 296 帧通过（en / zh-Hans 各 148 帧，SD 新增场景 99–148） |
| CI（`.github/workflows/ci.yml`） | `c2f2845` 四个任务一次全部通过：macOS（Odin 295 / 295，`swift test` 65 / 65）、Windows（Odin 296 / 296，宿主 `PiRemastered.Tests` 13 / 13）、插件（74 / 74）与零分叉 |
| 插件在 1.10.0 的包上 | 检查通过，`npm test` 74 / 74，插件代码与 `c2f2845` 相同 |
| 真机界面操作 | 未验证（Windows 与 macOS 的真机交互，包括中文输入法组字、候选框位置与换输入框时结束组字；Windows 的字体、标题栏与切换键）。Files 与 Changes 的内容只和真实 Pi、真实 `git` 的输出自动核对过，没有与经典模式的界面逐项对照 |

**macOS CI 的备用方案**：GitHub 排不到 macOS runner 时，用 Devin Cloud 的 macOS 环境（arm64）跑统一验证命令，SWE-2.1 模型免费。2026-12-24 已在上面跑通全部步骤。每次会话要补两处：按 `ci.yml` 安装 `wgpu-native` `v29.0.1.1`；默认的 Xcode 26.6 编不过 `PiKit`，用 `DEVELOPER_DIR` 指向 `/Applications` 里的 Xcode 27。结果不会出现在 GitHub 的检查里，记录时注明提交号与来源。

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

独占文件：`odin/src/proto/stream.odin`、`odin/src/engine.odin`、`odin/src/ui/shell.odin`、`odin/src/ui/widgets.odin`、`odin/src/engine_test.odin`、`odin/src/craft_test.odin`、`odin/tools/visual_review/main.odin`，以及新增的 `odin/src/ui/i18n.odin`、`odin/src/ui/locale_{darwin,windows,other}.odin`、`odin/src/honesty_test.odin`

- [x] **A1 发送模式**：新增 `Send_Mode :: enum {Steer, Follow_Up, Chat}` 替换字符串；`build_call_transcript_send` 的 `mode` 去掉默认值，改为必传。
- [x] **A2 新建会话**：`create_new_session` 传入选中的 `project_id`；没有选中项目时不带该字段。
- [x] **A3 时间戳**：`updatedAt`、`createdAt`、`resolvedAt` 按毫秒整数解析，字段改为 `*_ms: i64`；界面显示绝对时间（当天 `HH:MM`，否则 `MM-DD`），避免相对时间定时刷新。
- [x] **A4 路由**：
  - `classify_route` 识别 `~new/<ws>` 与以 `/settings` 结尾的 Settings 地址；
  - 新增 `open_in_classic(entry)`：先发 `navigate`，再发 `toggle`；
  - `odin/src/ui/` 里约 30 处直接写 `store.route_kind` 的跳转改走 `navigate_to_route`，地址见[附录 B](#附录-b经典模式地址)。
- [x] **A5 延迟拒绝**：`Decline` 点击后先挂起 5 秒再发 `inbox.respond`，期间可撤销。到点唤醒用现有的 `wakeup` 消息。切到经典模式时立即发出；断线时标为"未发送"并允许重试。
- [x] **A6 删除无答案的批准入口**：无障碍动作只保留 `Decline`，并走 A5 的同一条路径。
- [x] **A7 清理 `shell.odin` 的假数据**：`shell_init` 里的模型、思考深度、文件名、项目名、`plugins_pending_count = 1`；Rail 的假 Things；Changes 标签的兜底计数 `"3"`。
- [x] **A8 诚实性测试**：新增 `odin/src/honesty_test.odin`，用空 `Stream_Store` 遍历全部路由、Settings 分区、pane 与 Session Info 标签，断言绘制文本不含[附录 C](#附录-c诚实性测试的禁用文本) 的字符串。初始带一份按画板列出的豁免表，其他各线完成后删除自己的条目。同一次遍历还要用"伪语言"（每条文字都加标记）找出没有走键的界面文字，豁免按画板记录。
- [x] **A9 fixture 纠正**：测试与 `visual_review` 的数据改用插件真实的字段类型。
- [x] **A10 双语底座**：新增 `odin/src/ui/i18n.odin`，编译期嵌入 `i18n-tokens.json`，提供按键取文字与占位符替换（对照表里占位符与中文之间统一留空格，代入的值以汉字相接时去掉该空格）；语言按系统偏好顺序取第一个支持的（`zh*` 用简体中文，`en*` 用英文），都没有时用英文；`shell.odin`、`widgets.odin` 以及 A1–A9 新增或改到的文字全部改用键。S1 只跟随系统语言，切换入口在 S2。

### S1-B 插件与 S1-A 修复

独占文件
- 插件：`plugin/stream.ts`、`plugin/protocol.ts`、`plugin/test/**`、`docs/protocol.md`
- 修复：`odin/src/engine.odin`、`odin/src/proto/stream.odin`、`odin/src/ui/shell.odin`、`odin/src/ui/i18n.odin`（只追加键）、`odin/src/engine_test.odin`

插件部分：

- [x] **B1 严格作答**：`buildApproveAnswer` 只处理 `Question`。有选项时 `note` 必须与某一项完全一致，否则返回 `invalid`；无选项时 `note` 去掉首尾空白后不得为空，内容原样发送。
- [x] **B2 明确拒绝**：其余请求类型的 `approve` 返回 `unavailable`，消息说明需在经典模式处理。`reject` 对所有类型照常可用。
- [x] **B3 弃用 `inbox.undo`**：始终返回 `unavailable`，删除 `undo` / `reopen` 探测与 `recentInboxResponses`，删除测试里伪造的 `undo` 方法，在 `protocol.md` 标为弃用。
- [x] **B4 修正 Home 入口地址**：`BUILTIN_HOME_APPS` 的 `/inbox`、`/settings` 换成附录 B 的地址。设置地址需要根工作区 id，所以入口列表改为按根工作区生成。
- [x] **B5 跨端 fixture**：新增 `plugin/test/fixtures/*.json`，由插件测试断言与适配器输出一致，Odin 测试用 `#load` 读取同一份文件。先覆盖 `sessions.list`、`inbox.list`、`transcript.entries`。

S1-A 复查发现的问题（B6–B10 已用临时测试复现，B11 来自读代码，未在真机上验证）：

- [x] **B6 拒绝发出后断线**：状态永远停在"正在拒绝…"，重连后该请求既不能再次拒绝，也不会被清掉。断线时清空 `pending_calls`；重连后以第一份 `inbox.list` 快照为准：请求已不在等待列表就清除状态，仍在就标为"未发送"并可重试。
- [x] **B7 5 秒撤销不可靠**：
  - `view_resize`、`Host_Changed`、`Areas_Changed`、语言切换与无障碍快照会用过期的 `last_now_s` 重新布局，提前定下截止时间，下一帧就把拒绝发出去。截止时间只能由 `view_render_frame` 的真实时间确定。
  - 唤醒早到几毫秒时不出帧，也不再预约，拒绝会一直压着。早到时要为剩余时间重新发 `wakeup`。
  - 视图重新激活后，宿主的定时器可能已被取消（Windows 最小化时会停掉），需要重新预约。
- [x] **B8 提示条**：
  - 通用错误提示用 `last_now_s` 计时，距上一帧超过 2.6 秒时一出现就过期，用户看不到失败。改为从第一次真正显示时开始计时。
  - `approve` 失败也显示"无法拒绝该请求"。未决调用记下 `approve` 或 `reject`，只有 `reject` 用 `inbox.decline_failed`，其余用 `status.operation_failed`。
  - 连续拒绝两条、前一条失败时，失败原因会被后一条的提示盖掉。前一条的失败必须能看到。
  - "未发送"提示没有关闭办法，会一直挡住后面的所有提示。显示一段时间后收起，状态仍可由 `shell_inbox_decline_state` 查到。
- [x] **B9 发送失败丢失输入**：断线时在 Composer 按发送，文字被清空，请求被宿主丢弃，新建会话页还显示"正在创建会话…"。未连接时保留文字并提示未连接；`sessions.create` 或 `transcript.send` 返回错误或中途断线时，若 Composer 为空就放回原文。
- [x] **B10 新建会话的目标不一致**：`~new/<ws>` 指向不在 `store.projects` 里的工作区时，界面显示"不使用项目"，请求却带着该 id。查不到名称时显示该 id，显示与发送保持一致。
- [x] **B11 路由**：
  - 没收到 `hello` 时，地址里会写入不存在的工作区 `root`。根工作区未知时不发这次导航。
  - 经典模式会把 `/at/w/<id>` 替换成完整地址，按字符串去重因此失效，重复点击同一会话会多出一条历史记录。改为按目标去重：同一会话、同一 `~new` 工作区或同一设置页不重复发送，也不重新订阅。
  - 侧栏的 `Things` 按钮点了没有任何效果，先隐藏，等接上真实数据再恢复。菜单里的同名项由 C4 处理。

### S1-C 画板清理与 S1-B 修复

先做 C0，合并后 C1–C4 可由不同人并行。行号以 `f1306b0` 为准。

- C0 独占 `shell.odin`、`engine.odin`、`proto/stream.odin`、`honesty_test.odin`、`engine_test.odin`。C0 合并后，C1–C4 只在这些文件里删除自己的豁免，以及只为自己画板存在的状态与动作。
- `i18n.odin` 的键与 `i18n-tokens.json` 只追加。C1–C4 把自己文件里的界面文字全部改用键，对照表里大多已有，先查再补。
- 各画板的经典模式卡片统一用 `build_classic_fallback_card`，跳转统一用 `open_in_classic`，地址见[附录 B](#附录-b经典模式地址)。
- 没有订阅的数据不能写成"没有内容"。例如 Changes 在 S2 之前显示经典模式卡片，不显示"没有改动"。

**C0 共用修复**（除 C0.6 外都已用临时测试复现，未在真机上验证）

- [x] **C0.1 新建会话入口不一致**：`⌘N`、快捷菜单与无障碍的"新建会话"会立刻发送空的 `sessions.create`，凭空多出一个空会话；侧栏按钮、命令面板与经典模式则打开新建会话页。全部改为打开 `~new`，带上当前会话的项目，没有就用根工作区。`sessions.create` 只在新建会话页发送第一条消息时发出。
- [x] **C0.2 未连接时的写操作**：请求被宿主丢弃，界面没有提示，`pending_calls` 里的记录到重连后仍在。未连接时所有写操作（置顶、归档、停止、新建等）都不发送，提示 `status.not_connected`，也不记入 `pending_calls`。延迟拒绝沿用现有的"未发送"状态。
- [x] **C0.3 会话加载失败后无法重试**（B11 引入）：`transcript.entries` 订阅返回错误后，再点同一会话不发任何请求。`error` 帧带 `subId` 且对应当前订阅时，清掉该订阅 id，再次点击即可重新订阅，并让用户看到失败原因。
- [x] **C0.4 失败的文字放错会话**（B9 引入）：在会话 1 发送失败时，如果已切到会话 2，原文会出现在会话 2 的 Composer 里，再按发送就发给了会话 2。连发两条后断线，只恢复后一条，前一条丢失。改为：
  - 未决调用记下目标会话或 `~new` 工作区，原文只放回同一目标；用户不在那里就先保留，回到那里且 Composer 为空时再放回；
  - 多条失败的原文按发送顺序全部保留。
- [x] **C0.5 发送途中断线的提示**：新建会话时断线，提示仍是"正在创建会话…"。改为说明连接已断开、消息可能已经送达，避免用户直接重发。
- [x] **C0.6 挂起的拒绝遇到"在经典模式中处理"**（来自读代码）：切换会立即发出挂起的拒绝，与用户的选择相反。对同一条请求选择到经典模式处理时，先撤销挂起的拒绝再切换。
- [x] **C0.7 Inbox 按序号选中**：列表在出帧与操作之间变化时，用户对 B 点"拒绝"，实际拒绝的是 A；详情也会悄悄换成另一条。选中项与无障碍动作改按请求 id，请求消失后取消选中，不自动落到相邻的一条。会话列表的无障碍动作同样改按会话 id。
- [x] **C0.8 诚实性测试的盲区**：现在的测试从不打开菜单、命令面板与下拉框，也不渲染有消息的聊天页，那里的假数据全部漏过，因此只看豁免表为空不能证明清理完成。补上：
  - 快捷菜单、会话菜单、添加视图菜单及其全部子菜单，命令面板的每一页，每种下拉框；
  - 用 `plugin/test/fixtures/*.json` 渲染有内容的聊天页、Inbox 等待与历史；
  - 快捷键白名单只留 `shell_handle_key` 真正处理的按键；
  - 标题栏与标签的文字不再靠固定字符串名单放行；
  - 新命中的内容先登记为对应各线的豁免，由各线删除。

**C1–C4 各画板**

- [x] **C1 Inbox** — `board_inbox.odin`
  - 删除：3 条假历史与 `max(…, 3)` 计数、假命令框、两套假选项与预填备注、没有摘要时编造的引用、假作者 `blur-bench` / `Pi Agent`、每行固定的 `~/Projects/pi-roam-odin`、"记住选择"、`Allow once` / `Allow for this session` / `Submit`；`shell.odin` 里的 `inbox_radio_pick`、`inbox_remember_choice` 一并删除。
  - 详情只显示真实的标题、摘要、会话与时间；类型按真实的 `kind` 取 `inbox.kind.*`（现在 `pi.things.elevation` 显示为"提问"）。
  - 操作只有 `Decline` 与"在经典模式中处理"，后者打开该请求的地址。用 `shell_inbox_decline_state` 显示挂起（可撤销）、发送中、未发送（可重试）三种状态。
  - 历史：选中一条显示它的真实详情；`J` / `K` 在历史页按历史条数移动；`Open conversation` 打开该条自己的会话，不是当前会话。
  - 行上的 `⋯` 按钮实际是直接拒绝，改成拒绝图标与文字。
- [x] **C2 Home / Settings** — `board_home.odin`、`board_settings.odin`
  - 新建会话页：删除 `This device`、`~/Projects/<name>`、`feat/glass-menu` 与 3 个假建议。`Show me around` 在经典模式打开 `/?app=pi.onboarding.app`，现在两页上的它只会互相跳转。
  - Home：会话数用真实数据与 `home.sessions_active.*`；删除 7×3 的假条目网格、`10 things`、Radius 卡片、5 个假 Provider 与"已连接"提示，换成经典模式卡片。
  - Settings：Appearance 的背板与主题是真的，保留；删除无效的 `GLASS-ODIN RENDERING OPTIONS`；Providers、默认模型、Coding Tools、MCP、AGENTS.md、设备、Vault 换成经典模式卡片。
  - Account：四个分区现在都显示同一份快捷键列表。快捷键页只列真正能用的，删除没有作用的 `Reset shortcut`；其余分区换成经典模式卡片，删除 `Click`。
  - Plugins：整页换成经典模式卡片，不发 `settings.toggle_plugin` 与 Apply，S2 恢复。`shell.odin` 里的 `settings_checks`、`plugin_toggles`、`plugins_pending_count` 一并删除。
- [x] **C3 Coding** — `board_coding.odin`
  - 聊天：删除 `Subagents · 2 running`、`@src/ui/menu.odin` 引用条、固定插在第 2 条前的压缩标记、"思考了 12 秒"、`This device`、`CH 91% · $0.42`；没有真实用量时不显示上下文用量环。
  - 按钮：聊天的 `Copy` 写入剪贴板，`Quote` 插入 Composer；`Share` 在经典模式打开该会话；没有实现的附件、提及等按钮隐藏。
  - Composer 占位文字按场景取 `composer.*`，新建会话没有选项目时用 `composer.placeholder`。
  - Changes、Files、Terminals：保留读取 store 的渲染代码给 S2 用，没有数据时显示经典模式卡片；删除假 hunk、假提交、假文件树、假终端屏幕与评审线程，不再发 `files.read`、`terminals.create`。
  - Summary 与会话设置换成经典模式卡片。
  - 删除"邀请链接已复制""已创建终端""已回复代码评审"等未发生的成功提示。
- [x] **C4 协作与菜单** — `board_collab.odin`、`menu.odin`、`titlebar.odin`、`panes.odin`
  - Markdown、Canvas、HTML Widget、Session Info 换成经典模式卡片，删除其中全部未发生的成功提示；标签名改用类别名，不再叫 `Glass spec.md`、`Menu flow`、`Frame budget`、`Summary #3`。
  - `⌘K`：只列真实的会话、项目与主题；删除假消息、假模型、假思考深度、假文档，以及没有对应动作的页与命令；项目名的 `pi-roam-odin` 兜底也删除。
  - 模型与思考深度：没有真实列表与写入方法，删除下拉框、`.Set_Model` / `.Set_Thinking` 与"已切换"提示，S4 恢复。
  - 菜单：删除没有动作的项（`Copy`、`Quote in reply`、`Comment on line…`、`Blame line`、`Revert change…`、`Things here`、切换 `Things`）；`Split Down` 实际是向右分，删除；`Close the pane` 接上真实动作，否则删除；主题分组的数量用真实长度，不写死 28 与 15。
  - 快捷键标注：`shell_handle_key` 只处理 `⌘K`、`⌘N`、`⌘B`、`⌘,`、`F5`、`Esc`、Inbox 的 `J` / `K` 与输入框编辑键，其余标注全部去掉，包括 `Steer` 旁的 `⏎`。SD-B 实现后再逐个恢复。
  - 标题栏：删除头像 `C` / `Click` 与"重制"等中英混排文字，头像位置用通用图标；调试用的 `aim ±8 dp` 不显示在界面上。
  - 菜单标签现在是"中文 / English"连写，全部改用键，由调用方传入 `I18n_State`。

### S1-D 收尾：S1-C 修复与 CI

S1-C 的假数据清理已达标。审查 `42a6c1a` 时发现下列问题，多数是更早就有的。S1 完成标准第 6 条还没有满足，所以先修完再进 S2。标"复现"的已用探针测试确认，标"读码"的只读过代码，动手时先写出失败的测试。

**D1–D3 内容与会话对应**（先做，会把消息发错地方或显示错内容）

- [x] **D1 切换会话后仍显示上一个会话的消息**（复现）— `proto/stream.odin`、`shell.odin`、`board_coding.odin`
  - 现状：从 A 切到 B，B 的快照到达前一直显示 A 的消息；订阅出错或离线时永久如此。A 迟到的 `snap` 还会覆盖 B，连带运行状态，于是 B 上出现 A 的 `Stop`，按下去停的是 B。
  - 会话一变就清空消息、运行状态与旧订阅的错误，离线分支同样处理。`transcript.entries` 的 `snap` 与 `ops` 只接受当前 `subId`。
  - 会话页区分四种状态：加载中、加载失败（可重试）、未连接、确实没有消息。只有最后一种显示开始提示。
- [x] **D2 Composer 草稿跟着切换走**（复现）— `shell.odin`、`engine.odin`
  - 现状：Composer 只有一份文字。在 A 写了一半，或 A 发送失败后文字退回，切到 B 再按发送就发给了 B。
  - 草稿按目标保存：会话 id，或新建会话页的工作区 id。切走时存起，切回时恢复，光标位置一并保存；正在进行的输入法组字先取消。
  - 发送失败的文字回到自己目标的草稿：放在现有文字之前，单独成行，多条按发送顺序排列。规则与上游 `plugins/transcript/draft.ts` 一致，并替换现有的 `saved_drafts`。
- [x] **D3 离开新建会话页后仍被拉走**（复现）— `engine.odin`
  - 现状：在新建会话页发送后切到别的会话，创建成功时界面跳到新会话。
  - 只有仍停在发起创建的那一页时才跳转；否则只更新列表。上游 `start-composer.tsx` 也是这样处理。

**D4–D6 点了没有效果或效果不对**

- [x] **D4 Inbox 行内"拒绝"点不了**（复现）— `board_inbox.odin`
  - 现状：按钮只在卡片自身被悬停时创建，指针移到按钮上它就消失，按下没有任何效果，这一行也不会选中。
  - 指针在整张卡片范围内时按钮保持存在，按下期间不消失。用真实的移动、按下、松开事件测试，不要直接调用处理函数。
- [x] **D5 设置打开了错误的目标**（复现，目标地址已核对上游）— `shell.odin`、`menu.odin`、`board_settings.odin`、`board_coding.odin`、`proto/stream.odin`
  - "全局设置"（`⌘,`、菜单、命令面板）打开根工作区的 `/at/w/<root>/settings`，现在用的是当前会话。上游 `rail-foot.tsx` 的齿轮固定指向根工作区。
  - 右键某个会话选"打开会话设置"，打开的必须是被点的那个会话，现在是当前会话。
  - 会话设置的地址改为 `/at/w/<session>/-/~side/pi.coding.session-settings?app=pi.coding.app`（上游 `session-settings-route.ts`），附录 B 已更新。
- [x] **D6 窗格菜单**（复现）— `panes.odin`、`menu.odin`、`shell.odin`
  - "关闭窗格"现在只关掉当前标签，在 Chat 上则没有反应。改为关闭整个右侧窗格；没有可关的窗格时不显示该项。
  - "缩放"与"关闭窗格"只在 Coding 画面显示。现在在 Home 或 Inbox 使用，会悄悄改掉看不见的工作区。

**D7–D10 界面说法与真实状态不符**

- [x] **D7 Composer 看不到正在输入的内容**（复现）— `widgets.odin`、`board_coding.odin`
  - 现状：单行输入框不会横向滚动，文字超出宽度后光标跑到框外；`Quote` 接在已有文字后面，变成 `abc> line one`。
  - 光标始终可见，点选定位、选区与输入法候选框位置随滚动量换算。引用从新的一行开始。多行 Composer 仍在 S6 做，这里不提前。
- [x] **D8 状态与类型标签** — `board_coding.odin`、`board_inbox.odin`
  - 工具状态直接显示插件的 `running` / `done` / `error`（复现）：改用界面文字，未知值不显示标签；`honesty_test` 的 `collect_store_backend_texts` 不再放行 `tool_status`。
  - 不认识的请求类型显示为"权限请求"（复现）：改用中性名称，新增 `inbox.kind.other`。
  - 历史里已答复的提问显示为"已批准"（复现）：改用 `inbox.status.answered`。
  - "上一条 / 下一条"到头仍可点（复现）：到头时禁用。
- [x] **D9 没有数据时说"全部处理完毕"**（复现）— `board_inbox.odin`、`proto/stream.odin`
  - 未连接、加载中、加载失败与确实为空分开显示，等待与历史两页各用自己的空态文字。只有收到过快照才能说"全部处理完毕"。
- [x] **D10 连接完成前没有反应**（`⌘N` 复现，设置为读码）— `shell.odin`
  - `hello` 之前没有根工作区 id，按 `⌘N` 或打开设置什么都不发生。改为提示 `status.not_connected`。

**D11 小项**

- [x] 命令面板占位文字写着能搜索"文档"，实际不能，改掉这句。
- [x] 会话的无障碍 id 用满 1000 个后不再分配，新会话的右键与旁白失效。消失的会话 id 可以回收，但同一帧内不能换给别的会话。
- [x] `visual-review` 补上没有覆盖的画面：设置各分区、Account、Plugins、Inbox 历史、会话页的加载中与未连接，中英文各一张。

**D12 CI** — 独占文件 `.github/workflows/ci.yml`，可与上面同时做

- [x] 现有零分叉检查保持不变。
- [x] Ubuntu：Node 26.15.1，运行 `npm run check` 与 `npm test`。
- [x] macOS：Odin `dev-2026-12`，先 `make -C odin` 再跑 Odin 单测与 `swift test`。`Package.swift` 要求 macOS 26.2 以上，上游自己的 Mac 作业用 `xcode-27` 镜像，公开可用，采用同一个标签与 Xcode 27.2。缺少的 wgpu 静态库已由 E1 补上。
- [x] Windows：Odin 单测、`odin\build.ps1`、宿主编译、`PiRemastered.Tests`。
- [x] Odin 的 GPU 冒烟测试在没有显卡的 runner 上可能失败。若确需跳过，必须在日志里明确写出，不能静默通过。

### S1 完成标准

1. `honesty_test` 覆盖 C0.8 列出的全部画面，两张豁免表为空并通过。
2. 真机：在已有会话发送消息，Agent 开始运行；切到 `Chat` 发送时不触发 Agent。
3. 真机：从 Home、Settings、Inbox、会话页分别按 `F5`，经典模式落在同一页。
4. 真机：点 `Decline` 后 5 秒内撤销，请求仍在等待；不撤销则在经典模式显示为已拒绝。
5. 界面与无障碍树里都没有能触发 `approve`、插件开关或 Apply 的入口。
6. 界面上每个能点的控件都有真实效果：发出请求、改变界面或打开经典模式。
7. 系统语言为简体中文与英文时，各画面的界面文字分别为全中文与全英文，后端内容除外。
8. 统一验证命令全绿，CI 三个平台均有结果。

---

## 5. S2：订阅管理器与 7 个 topic

**目标**：界面展示的内容全部来自真实订阅，切换与断线不残留。

| 线 | 文件 | 工作 |
| :---: | :--- | :--- |
| **S2-A 底座**（先合并） | 新增 `odin/src/subscriptions.odin`；`engine.odin`、`shell.odin`、`proto/stream.odin`、`panes.odin`、`board_coding.odin`、`board_inbox.odin`、`ci.yml` | 先修 S1-D 遗留问题，再做统一的订阅管理器，任务见下方 E1–E11 |
| **S2-B 插件与 S2-A 修复**（先合并） | `plugin/protocol.ts`、`stream.ts`、`server.ts`、`test/`、`docs/protocol.md`；`engine.odin`、`subscriptions.odin`、`proto/stream.odin`、`shell.odin`、`panes.odin` | 先修 S2-A 遗留问题 H1–H6，再做协议扩展 P1–P5：改动范围、读取状态、Provider 登录状态、语言偏好 |
| **S2-C Coding 与 S2-B 修复** | `board_coding.odin`、`shell.odin`、`subscriptions.odin`、`proto/stream.odin`、`engine.odin`、`ui/` 布局与控件；`plugin/protocol.ts`、`stream.ts`、`test/`、`docs/protocol.md` | 先修 S2-B 遗留问题 J1–J5，再做 K1–K8：Changes、Files、Terminals 读 store，`Uncommitted / Branch` 切换，Tool 与 Thinking 独立折叠，大内容按可见行渲染 |
| **S2-D 其余画板与 S2-C 修复** | `board_home.odin`、`board_settings.odin`、`board_collab.odin`、`board_coding.odin`、`shell.odin`、`subscriptions.odin`、`proto/stream.odin`、`engine.odin`、`ui/core.odin`、`ui/virtual_lines.odin`；`plugin/protocol.ts`、`stream.ts`、`test/`、`docs/protocol.md` | 先修 S2-C 遗留问题 L1–L7，再做 M1–M7：Home、Providers、Plugins、Session Info 读 store；Plugins 开关与 Apply 用真实 id 与真实待应用数；Preferences 页接上主题与语言 |
| **S2 收尾** | `shell.odin`、`subscriptions.odin`、`proto/stream.odin`、各 `board_*.odin`、`plugin/stream.ts`、`docs/protocol.md` | 修 S2-D 遗留问题 N1–N8 |

### S2-A 底座与 S1-D 修复

审查 `5bb8cb7` 时发现下列问题，均已用探针测试或干净克隆复现。E1 已单独修复并先行推送，用来尽早拿到三平台 CI 结果；E2–E6 修完再做 E7–E11。

**S1-D 遗留问题**

- [x] **E1 macOS CI 跑不通** — `.github/workflows/ci.yml`
  - 现状：Odin 发布包只带 Windows 的 wgpu 库。macOS 作业在 `odin check` 报 `Could not find the compiled WGPU Native library`，后面的步骤都不会执行。
  - 安装 Odin 后，下载 `wgpu-native` `v29.0.1.1` 的 `wgpu-macos-aarch64-release.zip`，解压到 `$(odin root)/vendor/wgpu/lib/wgpu-macos-aarch64-release/`。已在干净克隆验证：补上后 `odin check`、单测 51 / 51、`make -C odin`、`swift test` 63 / 63 全部通过。
  - 下载的 Odin 与 wgpu 压缩包都核对发布页公布的 SHA-256。runner 是 arm64，删掉不存在的 `odin-macos-amd64` 分支。
  - 首次 CI 又发现一个产品问题：系统时区为 UTC 时，界面所有时间都是空的。Odin 用 `(nil, true)` 表示 UTC，原代码把 `nil` 当成时区未知。已在 `8216132` 修复。runner 的时区是 UTC，本机模拟 CI 时要设 `TZ=UTC`。
  - `macos-26` 的 Xcode 26.6（Swift 6.3.3）编不过上游 `PiKit`：`ImageResource.piLogo` 由 SwiftPM 的 `swiftbuild` 生成，它从 Swift 6.4 起才是默认构建方式。改用与上游相同的 `xcode-27` 与 Xcode 27.2。
- [x] **E2 输入的文字会消失**（D2 带来的回归）— `shell.odin`、`engine.odin`
  - 启动后还没连上就开始输入，会话列表一到，界面自动选中第一个会话，文字被清空且没有保存。
  - 在根工作区的新建会话页输入，`hello` 到达后草稿键从 `new:ws_root` 变成 `new:`，文字从界面上消失。
  - 账号下还没有会话时，创建失败的文字存进了 `new:`，当前画面的输入框是空的，用户看不到。
  - 打开设置或账号弹窗时，背后的输入框变空，关闭后才恢复。
  - 规则：没有当前会话的 Coding 画面与根工作区的新建会话页共用一份草稿，因为两处发送的结果相同；`hello` 前后键保持一致；弹窗不算切换目标；自动选中会话只在输入框为空且没有组字时发生。任何时候都不能丢掉用户输入的文字。
- [x] **E3 重连后消息被清空**（D1 带来的回归）— `proto/stream.odin`、`board_coding.odin`
  - 同一个会话重新订阅时保留已有消息，新快照到达后再替换，断线期间也照常可读。只有换了会话才清空。
  - 断线时运行状态已经不可信，`Stop` 禁用。
- [x] **E4 迟到的路由回报把用户拉回去** — `engine.odin`、`proto/stream.odin`
  - 现状：快速从 A 点到 B，隐藏页随后才回报 A，界面切回 A，再切到 B。期间输入的字进了 A 的草稿。
  - 记录已发出、还没回报的 `navigate`。回报的是较早的一条就忽略；是最新一条就清空记录；都不匹配说明用户在经典模式里跳转了，照常接受并清空记录。
- [x] **E5 新建会话的两处遗漏**（D3 带来的）— `engine.odin`、`proto/stream.odin`、`widgets.odin`、`menu.odin`、`shell.odin`
  - 离开后创建成功，侧栏出现一行原始 id（如 `ses_new_abc`）。凡是没有标题的会话，侧栏、命令面板与标题处都改用界面文字，不显示 id。
  - 在新建会话页上打开了账号弹窗时，创建成功后不会进入新会话。弹窗下面仍是发起创建的那一页，应当进入。
- [x] **E6 单窗格时看不到打开的视图** — `shell.odin`、`panes.odin`
  - 现状：缩放后或窗口窄于 860 dp 时固定显示左侧 Chat。放大右侧窗格，留下的却是 Chat；"添加视图"与"打开会话设置"都没有可见效果。
  - 单窗格时显示当前窗格，打开视图后切过去。标签条要能回到另一侧，窄窗口下也一样。"哪些窗格可见"只写一个过程，E7 也用它。

**订阅底座**

- [x] **E7 由状态推导订阅** — 新增 `odin/src/subscriptions.odin`
  - 一个纯函数从 store 与 shell 算出应有的订阅，另一个过程与现有订阅比对，只发差异，先 `unsub` 再 `sub`。`engine.odin` 与 `shell.odin` 里直接调用 `build_sub_*`、`build_unsub` 的地方全部删除，界面只改路由、会话与窗格。
  - 选中会话不再由 `build_sub_transcript` 顺带完成，构造请求的过程不改 store 里的当前会话。

| topic | 何时需要 | 参数 |
| :--- | :--- | :--- |
| `sessions.list`、`inbox.list` | `hello` 之后一直 | `workspace` 为根工作区；无 |
| `transcript.entries` | 有当前会话 | 会话、主对话。后来才得知主对话时不重订 |
| `files.tree` | Coding 且 Files 可见 | 会话、路径 |
| `git.status`、`git.diff` | Coding 且 Changes 可见 | 会话；`git.diff` 另带路径与提交 |
| `terminals.list` / `session.info` | Coding 且对应窗格可见 | 会话 |
| `home.overview` / `settings.overview` | Home / 设置与 Plugins | 无 |

  - 本轮只启用前三个 topic。其余的推导与测试写好，由一个启用集合挡住，S2-C、S2-D 做好画板后各自打开，避免数据先到、画板还是半成品。
- [x] **E8 按 `subId` 接收** — `proto/stream.odin`
  - 所有 topic 的 `snap` 与 `ops` 只接受当前 `subId`，其余丢弃。参数变化时清空该 topic 的旧数据；参数不变的重订保留旧数据（E3 的通用做法）。
- [x] **E9 每个 topic 的状态** — `proto/stream.odin`、`board_inbox.odin`、`board_coding.odin`
  - 统一为未连接、加载中、就绪、失败四种，替换 `transcript_loaded`、`transcript_error`、`inbox_loaded`、`inbox_error`。
  - 带 `subId` 的 `error` 只改该 topic 的状态，不再弹"操作失败"。出错的订阅先退订，因为插件的 `emitError` 不会自己结束订阅。
  - 失败时保留已有内容，并提供重试。现状：Inbox 刷新偶尔失败一次，就一直显示加载失败，没有重试，切走再回来也不恢复，直到重连。
- [x] **E10 断线与重连**
  - 断线清空订阅记录，不清空内容。`hello` 之后按当前状态重订一次，每个 topic 只发一条。
- [x] **E11 测试**
  - 把推导函数做成表驱动测试，覆盖上表每一行，包括缩放与窄窗口。
  - 连续切换 3 个会话、开关窗格、出错重试、断线重连后，模拟服务端一侧的有效订阅与应有订阅完全一致，没有重复，也没有遗漏退订。
  - 静止后不再请求帧，重复比对不产生任何消息。

留到以后：输入框里的换行现在画不出来，退回的多条文字与引用看起来连在一起，由 S6 多行 Composer 解决。

### S2-B 插件与 S2-A 修复

审查 `fd41535` 时发现下列问题，H1–H5 与 H6 前三条均已用探针测试复现。先修 H1–H6，再做 P1–P5。

**S2-A 遗留问题**

- [x] **H1 连接被替换后界面冻结**（E7、E10 带来的回归，最严重）— `engine.odin`、`subscriptions.odin`
  - 现状：隐藏页重新加载后再次报 `live`，宿主会换一条新连接，但两端都不上报旧连接已关闭（macOS `HostTransport.start` 用 `notify: false`，Windows `OdinTransport.Connect` 取消旧连接时提前返回）。Odin 以为订阅还在，新连接上一条 `sub` 都不发，内容停在旧数据，状态却显示就绪。
  - 新连接的 `hello` 到达之前，用户按 Enter 会直接发送。旧连接上没有答复的请求也不会清理，文字可能丢失。
  - `view_handle_transport_open` 发现旧连接还没关闭时，先走一遍与 `view_handle_transport_closed` 相同的清理：退回未答复的文字、清空订阅记录、重置握手状态。两处共用一个过程，不改宿主。
- [x] **H2 迟到的路由回报仍会把用户拉回去**（E4 没修完）— `engine.odin`、`proto/stream.odin`
  - 现状：隐藏页对一次 `navigate` 会回报两次，先是到达地址 `/at/w/<id>`，查到位置后再报完整地址 `/w/…/<id>`。现在匹配一次就删掉记录，第二次回报被当成用户在经典模式里跳转。
  - 复现顺序：依次点 A、B，收到 A 的两次回报；或 A 已确认，点 C，再收到 A 的完整地址。两种情况都会切回 A，之后输入的字进了 A 的草稿。
  - 记录按发出顺序保留，已确认的最新一条也留着；用一个只向后移动的位置匹配回报。匹配到较早的记录就忽略，匹配到最后一条就接受，都不匹配才算用户自己跳转，接受并清空。隐藏页重新报 `live`、或切到经典模式（`active == false`）时清空记录。
  - A→B→A 时界面始终停在 A。用户在经典模式里的跳转必须照常跟随。
- [x] **H3 看不见的输入框仍在接收输入**（E6 暴露出来的）— `shell.odin`、`panes.odin`
  - 现状：单窗格显示文件或会话设置时，键入的文字进了隐藏的输入框，按 Enter 会直接发给 Agent。
  - Chat 不可见时，输入框不获得焦点，不接受键入、粘贴与输入法文字，Enter 不发送。切回 Chat 后恢复。判断用 `panes.odin` 里现有的 `panes_visible`。
  - 窄窗口里从新建会话页创建成功后，应当显示 Chat。现状是停在上次打开的文件窗格。
- [x] **H4 会话列表加载失败时谎称没有会话**（E9 带来的回归）— `shell.odin`、`docs/i18n-tokens.json`
  - 现状：`sessions.list` 还在加载或已经失败，侧栏都显示"暂无会话，点击 + 新建。"，没有错误，也没有重试。
  - 侧栏按 `topics[.Sessions_List]` 显示四种状态：未连接、加载中、失败（带重试，走 `shell_request_topic_retry`）、确实为空。失败时保留已有的会话行。
- [x] **H5 消息可能发给错误的会话** — `shell.odin`、`proto/stream.odin`
  - 现状：路由指向的会话不在 `sessions.list` 里时（列表未到，或没有权限），原来选中的会话 `ses_a` 仍是当前会话，文字发给了 `ses_a`；没有选中会话时，草稿存在 `session:ses_b` 下，Enter 却在根工作区新建了会话。
  - 草稿键、发送目标与 `transcript.entries` 的订阅都只由当前路由决定。列表就绪前不发送，保留文字并说明原因。列表就绪后，路由里的 id 不是已知项目，就按会话处理，能不能用由订阅结果决定。
- [x] **H6 小项** — `shell.odin`、`proto/stream.odin`
  - `hello` 到达时合并草稿会覆盖 `new:` 里已有的文字。两边都有文字时都保留，换行连接。
  - 停在设置页时，输入法提交的文字进了隐藏的输入框。`shell_ime_commit` 与 `shell_ime_compose` 使用和 `shell_insert_text` 相同的判断。
  - `extract_new_session_project_id` 在已知根工作区时，不应把 `/w/ws_proj/-/~new/ws_proj` 当成根工作区。按形状猜测只用于根工作区未知时。
  - 删除没有调用者的 `store_switch_session_offline`。

**插件与协议**

全部是可选字段，写进 `protocol.md` 时注明上游来源。

- [x] **P1 改动范围** — `git.status`、`git.diff` 的参数增加 `scope?: "uncommitted" | "branch"`
  - `uncommitted` 只取 `revisions` 里 `kind: "working"` 的一项，`from` 与 `to` 都是它；没有这一项就返回空列表。缺省与 `branch` 保持现有行为。`git.diff` 同时带 `commit` 时以 `commit` 为准；没带 `path` 时，自动选中的文件也按 `scope` 取。
  - `scope` 是订阅参数，变化时必须重订。
- [x] **P2 不再把读不到说成没有改动** — `git.status`、`git.diff`
  - 现状：不是仓库、机器离线与确实没有改动，返回的都是同一个空列表。增加 `state?: "noRepository" | "unavailable"`，正常时不带。
  - 上游会把含 100 个以上新文件的目录合并成一项 `folders`，超过上限时 `cut` 为真，插件目前都丢弃了。`git.status` 增加 `folders?: Array<{ path, files }>` 与 `cut?: boolean`。
  - 补丁被截断时（上游的 `cut` 或插件自己的长度上限），`git.diff` 带 `truncated: true`。
  - `replace_git` 与 `replace_diff` 同步这些字段，`sameGitSnap` 与 `sameGitDiffSnap` 也要比较它们，否则状态变化推不出去。
- [x] **P3 Provider 登录状态** — `settings.overview`
  - 现状：`connected` 取自"没有隐藏且可用"，登录过期仍显示已连接。
  - `providers` 增加 `status?: "signedIn" | "signInAgain"`，来源是上游 `ModelProvider` 接口的 `info.status`，用公开的 `thingAs`（`v1/server`）以当前用户身份持有。`connected` 等于 `status == "signedIn"`。没有读取权限或 kind 未安装时不带 `status`，界面不显示登录状态，不猜。
  - 登录状态变化时推送更新；持有的引用随列表变化与退订一起释放。
- [x] **P4 语言偏好** — 新 topic `preferences`、新方法 `preferences.set_language`
  - 来源是 `@earendil-works/pi-roam/v1/preferences` 的 `MyPreferences`，键 `pi.chrome.language`，以当前用户身份访问。`snap` 为 `{ language: string | null }`，`ops` 为 `replace_preferences`，经典模式里改了语言要能推送过来。
  - `set_language` 只接受 `zh-Hans`、`en` 与 `null`，其余返回 `invalid_params`。写入时的 `version` 用刚读到的 `current.version`。读到 `0` 表示该偏好没有注册，订阅与写入都返回 `unavailable`，不能当成"跟随系统"。
- [x] **P5 Odin 接收端** — `proto/stream.odin`、`subscriptions.odin`、`engine.odin`
  - 解析 P1–P4 的全部字段并存进 store，与插件共用 `plugin/test/fixtures/` 里新增的 JSON。旧插件不发这些字段时，行为与现在一致。
  - `git.status`、`git.diff` 的请求构造带上 `scope`，推导默认取 `uncommitted`。这两个 topic 仍不启用，由 S2-C 打开。
  - `preferences` 不依赖画板，本轮启用：`hello` 之后一直订阅，收到后立即切换界面语言。`null` 跟随系统，`zh-Hans` 与 `en` 照用，其他语言显示英文且不回写。订阅失败时保持当前语言，不弹提示。设置里的语言选项由 S2-D 接上。

**测试**

- 不经过关闭、直接换连接：3 个 topic 各重订一次，`hello` 之前不发任何请求，未答复的文字回到输入框。
- 路由回报：H2 的两个顺序、A→B→A、只回报最后一次、经典模式里的真实跳转。每个都检查当前会话与草稿归属。
- H3–H6 每条至少一个先失败后通过的测试。
- 插件的 mock 只出现上游契约里有的成员；每个新增的持有都断言退订后已释放。

### S2-C Coding 画板与 S2-B 修复

审查 `ea5f305` 时发现下列问题，J1–J5 均已用探针测试复现。先修 J1–J5，再做 K1–K8。

**S2-B 遗留问题**

- [x] **J1 列表出错会中断正在看的会话**（H5 带来的回归）— `proto/stream.odin`
  - 现状：当前会话不在 `sessions.list` 里（例如别人分享的会话）时，列表订阅一报错，路由目标就从"会话"退回"未确定"，正常工作的 `transcript.entries` 被退订，发送也被挡住。断线重连时同样要等列表就绪。
  - 已经按会话打开过的 id（等于 `active_session_id`）继续按会话处理，除非列表确认它是项目。
- [x] **J2 目标未确定时聊天区提示错误** — `board_coding.odin`
  - 现状：路由已指向某个会话，列表还在加载或已经失败，聊天区却显示"选择左侧会话，或在下方开始新对话"。
  - 加载中显示加载画面；列表失败显示 `rail.load_failed` 与重试，重试的是 `sessions.list`。
- [x] **J3 切换窗口后输入框失去焦点** — `engine.odin`、`shell.odin`
  - 现状：命令面板打开时切到其他应用再回来，关闭面板后输入框没有焦点，Enter 与退格无效。`view_set_focus(false)` 清掉了恢复标记，`view_set_focus(true)` 时输入框还不可见，没有重新记上。
  - 窗口重新获得焦点而输入框不可见时记下恢复标记，可见后恢复。停在文件窗格、设置页时同理。
- [x] **J4 提前输入的草稿会找不到** — `engine.odin`、`shell.odin`
  - 现状：列表就绪前在项目路由下输入的文字存在 `session:<项目 id>`。用户先离开、列表后就绪，再回到该项目时用的是 `new:<项目 id>`，输入框是空的。
  - 列表就绪时，把所有 `session:<已知项目 id>` 的草稿并入 `new:<项目 id>`，不要求当前正停在该项目。
- [x] **J5 一个 Provider 出错拖垮整个设置页** — `plugin/stream.ts`
  - 现状：任一 Provider 抛出意外错误时，整个 `settings.overview` 订阅失败；任一 Provider 没有响应时，首个 `snap` 一直不发。`info` 监视报 `failed` 或已终止（例如权限被收回）后，界面仍显示"已登录"。
  - 首个 `snap` 不等待 Provider 状态，状态到了再推送。单个 Provider 失败只影响它自己：不带 `status`，下次列表变化时重试。
  - `info` 监视收到 `failed` 或 `closed` 结束后去掉 `status` 并推送。`failed` 之后又收到值时恢复。

**数据面补充**

- [x] **K1 读不到不等于空** — `docs/protocol.md`、`plugin/protocol.ts`、`plugin/stream.ts`、`proto/stream.odin`
  - 现状：机器离线、没有权限、读取失败时，`files.tree` 与 `terminals.list` 返回空列表，和真正的空目录分不开。上游 `FolderListing.status`（`reading`、`read`、失败）专门区分了这几种情况，插件没有上报。
  - `files.tree` 增加 `state?: "unavailable"`、`error?`（上游给出的失败原因，原样显示）与 `total?`（上游 `count`）。`replace_tree` 同步这些字段，首个 `snap` 之后状态变化也要推送。上游每次只列一页，`total` 大于已列出的数量时界面说明还有多少项没有显示。
  - 上游会缓存目录的读取结果，只在 `refresh` 时重读。新订阅打开时若目录已经读过或读失败，插件调用一次 `refresh`，这样重试与重新进入都能看到新内容。
  - `terminals.list` 增加 `state?: "unavailable"`：没有可用的机器或一台都连不上时带上。
  - `files.read` 增加 `truncated?: boolean`，插件按 512 KB 截断时带上。

**Coding 画板**

- [x] **K2 启用订阅** — `subscriptions.odin`
  - 启用 `files.tree`、`git.status`、`git.diff`、`terminals.list`。只在对应窗格可见时订阅，隐藏即退订。
  - 每个窗格统一五种画面：未连接、加载中、失败加重试、确实为空、有内容。不再用经典模式卡片代替空态，仍保留"在经典模式中打开"的入口。`state: "unavailable"` 也给重试，插件只在工作区有活动时才会自己刷新。
- [x] **K3 Changes** — `board_coding.odin`、`shell.odin`
  - `Uncommitted / Branch` 切换，默认 `Uncommitted`，按会话记住（现在的 `sh.git_scope` 是全局的）。切换后旧内容立即清空并显示加载中。
  - 点文件行切换下方 Diff 的文件（改 `git.diff` 的 `path`）。选中的文件从列表里消失时回到自动选择。
  - 渲染全部 hunk。新增、删除、重命名、复制、类型变化都有状态标记；二进制文件与没有文本改动的文件显示说明，不显示空白。`folders`、`cut`、`truncated` 都有对应说明。
  - 不是仓库、机器离线、没有改动是三句不同的话，文案用现有的 `changes.no_repository`、`changes.nowhere`、`changes.no_changes`。
  - `Unified / Split` 现在点了没有效果，S7 做好并排布局前不显示。
  - 标签上的数字只在 `git.status` 就绪且属于当前会话时显示。
- [x] **K4 Files** — `board_coding.odin`、`proto/stream.odin`
  - 点目录进入该目录，顶部有返回上级，最高到会话的工作目录。更往上与树形展开留给 S7。
  - 点文件发 `files.read`。读取中、失败加重试、二进制、过大截断各有说明。答复到达时会话或所选文件已经变了，就丢弃。
  - 按行首单词猜关键字颜色的代码删掉，S5 之前代码用单一颜色。
- [x] **K5 Terminals** — `board_coding.odin`
  - 列表显示真实的标题与运行状态。屏幕区域是经典模式卡片。列表行没有独立的经典模式地址，点了只会高亮，因此不做成可点的样子。
- [x] **K6 Tool 与 Thinking 折叠** — `board_coding.odin`、`shell.odin`
  - 按 `entry.id` 各自记住展开状态。现状是一个全局开关，点一条会展开全部。
  - Tool 输出默认收起，运行中与失败的展开；用户手动改过的以用户为准。流式更新与重连后保持不变，换会话时清理。
- [x] **K7 大内容不卡** — `ui/`
  - 文件与 Diff 都可能到 512 KB。只为可见行创建控件，滚动条高度按全部行计算，长行折行后的高度也要正确。
  - 用 10,000 行的文件与 10,000 行的 Diff 测试：每帧控件数有上限，滚动到底能看到最后一行，静止后不再请求帧。
- [x] **K8 测试与截图**
  - J1–J5 每条先写一个会失败的测试。每个窗格的五种画面都有测试。旧会话、旧文件、旧范围迟到的数据不进入当前界面。
  - `files.tree`、`terminals.list`、`files.read` 的新字段加进两端共用的 fixture。
  - 截图补 Changes 两种范围、非仓库、Files 目录与二进制、Terminals 列表，深色浅色、中英文各抽一组。

### S2-D 其余画板与 S2-C 修复

审查 `5525dc0` 时发现下列问题，L1–L6 均已用探针测试复现。先修 L1–L7，再做 M1–M7。

**S2-C 遗留问题**

- [x] **L1 单行很长的文件会卡死界面**（最严重）— `ui/core.odin`、`ui/virtual_lines.odin`、`board_coding.odin`
  - 现状：`ui_wrap_text_lines` 每加一个字符就从行首重新测量，耗时随行长按平方增长，而且可见行每一帧都重新折行。实测单行 8 / 16 / 32 KB 时，稳定后每帧分别是 27 / 94 / 349 ms；压缩过的 JS 或单行 JSON 有几百 KB，界面会停住。Diff 同样受影响。
  - 折行改为一次遍历：逐字累加宽度，每个字符只测量固定次数。结果与现在的断行位置一致（中英文混排、空格、标点规则不变）。
  - 按"折行后的行"做虚拟化，而不是按源文件的行：一个 512 KB 的单行折成几千行时，也只为可见的部分创建控件。行号只在源行的第一段显示。
  - 折行结果缓存在 `Virtual_*_Cache` 里，绘制时不再重复折行。每行带制表符的文件改变宽度时，实测一步要 389 ms，也由此解决。
- [x] **L2 大文本文件被说成二进制** — `plugin/stream.ts`、`docs/protocol.md`、`proto/stream.odin`、`board_coding.odin`
  - 现状：上游对超过 1 MiB 的文件只返回大小（`kind: "download"`），插件一律标成 `binary: true`，1.5 MB 的日志显示"二进制文件：无法预览"。
  - `files.read` 增加 `tooLarge?: boolean`，大小超过上游上限时带上，不再带 `binary`。界面显示 `files.too_large` 与文件大小，并给经典模式入口。
- [x] **L3 慢目录被说成空目录** — `plugin/stream.ts`
  - 现状：目录 1.5 秒还没读完，插件就发出空列表，界面显示"空文件夹"。重新读取期间，`total` 会短暂丢失。
  - 首次读取完成（或失败）之前不发 `snap`，界面保持加载中，取消订阅要能随时结束等待。之后重读期间沿用上一次的 `state`、`error`、`total`。
- [x] **L4 进了打不开的目录就出不来** — `board_coding.odin`
  - 现状：子目录没有权限或已被删除时，整个窗格换成错误画面，顶部的"返回上级"也没有了，只能换会话。
  - `unavailable` 与订阅失败时保留顶栏（路径、返回上级、刷新），错误只占内容区。
- [x] **L5 回到会话后不能返回上级** — `proto/stream.odin`、`shell.odin`
  - 现状：在会话 A 进入 `/repo/src`，去项目页再回到 A，目录停在 `/repo/src`，工作目录却被重新记成 `/repo/src`，"返回上级"消失。
  - 目录位置与工作目录要么一起保留，要么一起重置。工作目录只能取自不带 `path` 的那次订阅的结果。
- [x] **L6 没有会话时说成未连接** — `board_coding.odin`
  - 现状：已连接、但停在项目路由（没有会话）时，三个窗格都显示"未连接"。
  - 没有会话时显示"打开一个会话后，这里会显示它的内容"（新增键），不提连接。
- [x] **L7 错误原因说错** — `plugin/stream.ts`、`docs/protocol.md`、`board_coding.odin`
  - 现状：Changes 在机器离线时显示"此对话不在任何文件夹中工作"；Files 在没有权限时标题是"无法连接到此机器"。
  - `git.status`、`git.diff` 的 `unavailable` 增加 `reason?: "noFolder"`（会话没有工作位置）与 `error?`（上游原文）。只有 `noFolder` 才用 `changes.nowhere`，其余用 `changes.load_failed` 加原文。Files 的标题改用 `files.load_failed` 加原文。

**数据面补充**

- [x] **M1 没有数据不等于没有内容** — `docs/protocol.md`、`plugin/protocol.ts`、`plugin/stream.ts`、`proto/stream.odin`
  - `settings.overview`：读不到 Provider 列表时不带 `providers`（现状是空数组）。不是所有者时本来就不带 `plugins`，Odin 要能区分"没带"与"空数组"。
  - `plugins[]` 增加 `state?`（上游 `PluginEntryState` 的 `kind`）与 `locked?: boolean`（`switch` 为 `null`、`required` 或已锁定，不能切换）。现在的 `pending` 把"内容有更新"与"等待安装"也算在内，不能拿来判断"待启用"。
  - `settings.toggle_plugin` 被拒绝时，错误信息说明原因：需要一起切换哪些插件（上游 `also`），或被谁挡住（`blocked`）。不自动连带切换。
  - `settings.apply_plugins`：上游 `apply` 只返回序号，成败记录在 `lastApply`（`ApplyRecord`）里。某一步停止、某个宿主或插件失败时返回错误，不能算成功；需要重启时带 `restartNeeded?: true`。
  - `home.overview` 增加 `globalThingsState?: "unavailable"`，`session.info` 增加 `state?: "unavailable"`：没有读取权限时带上，不显示成空。
  - `session.info` 的 `trace[].ms` 为 `0` 表示没有耗时数据，界面不显示"0 ms"。

**其余画板**

- [x] **M2 启用订阅** — `subscriptions.odin`
  - 启用 `home.overview`、`settings.overview`、`session.info`。Home 需要前两个，设置中心与 Plugins 页需要 `settings.overview`，`session.info` 只在该窗格可见时订阅。
  - Account 弹窗盖在页面上时，按弹窗下面的页面推导，打开与关闭弹窗都不引起退订和重订。
  - 每处都有五种画面：未连接、加载中、失败加重试、确实为空、有内容，另加"没有权限"。
- [x] **M3 Home 与 Providers** — `board_home.odin`、`board_settings.odin`
  - Home 左栏显示全局条目与总数，右栏显示 Provider 列表：名称、登录状态、模型数。没有 `status` 时不显示登录状态，不猜。
  - 设置中心的 Model Providers 页用同一份数据。添加、登录与其他设置走经典模式。其余设置分类仍是经典模式卡片。
  - 画板里的导览、选择提供商、缓存选项、模型列表没有数据来源，不显示。
- [x] **M4 Plugins** — `board_settings.odin`
  - 按 `source` 分"你的插件"与"Earendil"两组，显示名称、状态、错误原文、开关。`locked` 的开关不可点并说明原因。不是所有者时说明只有所有者能管理，给经典模式入口。
  - 开关发送真实 id，等待期间禁用；界面以服务端推送的状态为准，失败时恢复原状并在该行显示原因。`pendingApply` 大于 0 时才显示"应用 N 项更改"。
  - Apply 期间按钮显示进行中。成功才提示已应用。应用过程可能让本插件重新加载、连接断开，这时结果未知：重连后重新读取列表，不报成功也不报失败。
  - 停用本插件（`clickpm.odin`）前要求确认：停用并应用后重制版会断开，需要在经典模式重新启用。
  - 画板里的添加插件、检查更新、丢弃更改、重启没有后端，不显示。
- [x] **M5 Preferences** — `board_settings.odin`、`shell.odin`
  - 按 `AccountPreferences` 画板接上主题与语言。主题沿用设置里已有的主题切换，两处状态一致。
  - 语言三项：系统语言、简体中文、English，点选后发 `preferences.set_language`。选中项以服务端推送为准，等待期间禁用，失败时说明原因并保持原选项。偏好读不到时禁用并说明。经典模式选了其他语言时显示该语言标签，不改写。
  - 字号、详细程度、起始应用没有后端，不显示。
- [x] **M6 Session Info** — `board_collab.odin`
  - 四个标签：概览、跟踪、提示词、任务。没有数据来源的"上下文"与"数据"标签不显示。
  - `tokensUsed` 标为"累计用量"，不与 `tokensLimit` 相除，也不画用量环。没有的字段不占位。
  - 跟踪显示步骤、耗时、状态，不画时间轴（协议里没有开始时间）。提示词可能有 64 KB，用 L1 的虚拟化渲染。
- [x] **M7 测试与截图**
  - L1–L7 每条先写一个会失败的测试。L1 用"测量次数随长度线性增长"和"每帧控件数上限"断言，不用耗时断言。
  - M2–M6 每处的各种画面都有测试；开关与 Apply 的成功、拒绝、失败、中途断线；语言切换的成功、失败、外部改动；本插件停用确认。
  - 新字段加进两端共用的 fixture。`honesty_test` 覆盖新画面，豁免表保持为空。
  - 截图补 Home、Providers、Plugins（所有者与非所有者）、Preferences、Session Info 四个标签，深色浅色、中英文各抽一组。

### S2 收尾：S2-D 修复

审查 `438a358` 时发现下列问题，N1–N7 用探针测试或读代码确认。

- [x] **N1 macOS 上部分字母被当成控制键**（最严重，S1 之前就有）— `shell.odin`
  - 现状：宿主发送平台原生键码，Odin 却把 Windows 与 macOS 两套键码放在一起判断。macOS 的 `W` 是 13，等于 Windows 的 Enter，打 `w` 会直接发送消息；打 `c` 会删掉前一个字；`l`、`p`、`m`、`'` 被吞掉。
  - 每个键只按当前平台的键码判断，对照表集中在 `key_code_for`。
- [x] **N2 打开设置后背景换了页面** — `proto/stream.odin`、`subscriptions.odin`、`shell.odin`
  - 现状：在 Home 打开设置或 Account 弹窗，背景变成 Coding 工作区；在会话上打开设置，Changes、Files 等窗格被退订，关闭后重新加载。
  - 设置与 Account 弹窗一样，盖在来源页面上：背景与订阅都按来源页面推导，打开与关闭不引起其他 topic 退订和重订。来源页面在 `store_set_route` 里统一记录，从经典模式打开设置时同样有效。
- [x] **N3 刷新时内容闪成"加载中"** — 各画板
  - 刷新、断线重连、切回页面时保留已有内容，新数据到了再替换。只有第一次加载显示"加载中"；读取失败时显示错误与重试。
- [x] **N4 说了没有根据的话** — `board_settings.odin`、`board_home.odin`、`i18n-tokens.json`
  - 有插件加载失败时标题仍写"所有插件均已是最新"，改为只在没有待应用更改时显示"没有待应用的更改"。
  - 读取失败一律写成"没有权限"，改为"无法读取……，可能没有权限"。服务端重启后仍提示需要重启，改为断线即清除。Session Info 的模型名被标成"模型提供商"，改为"模型"。
- [x] **N5 Session Info 缺少部分状态** — `board_collab.odin`
  - 上游 `StopReason` 与 `RunState` 的全部取值都有对应文字，新增"达到长度上限"。
- [x] **N6 Apply 结果未知时报成功** — `plugin/stream.ts`、`docs/protocol.md`
  - 5 秒内没有收到对应序号的 `ApplyRecord` 时返回错误，说明结果未知，请查看插件列表。
- [x] **N7 停用确认框没有挡住其他操作** — `shell.odin`
  - 确认框打开时独占键盘，全局快捷键不生效。离开 Plugins 页时关闭确认框，不当作确认。
- [x] **N8 测试使用契约里没有的返回值** — `engine_test.odin`
  - 开关与 Apply 的返回帧改用 `docs/protocol.md` 规定的字段。

### S2 数据语义与完成标准

**数据语义**
- `scope` 缺省时保持现有行为，由 Odin 显式发送 `uncommitted`。上游 `Stack.revisions` 最新在前，未提交改动是 `kind: "working"` 的首项；没有改动时返回空列表，不回退到分支范围。
- `session.info` 的 `tokensUsed` 是累计用量，界面标为"累计"，不与 `tokensLimit` 相除。上下文用量环在 S3 有正确数据前保持隐藏。
- 终端只显示真实列表，屏幕区域是经典模式卡片。

**完成标准**
1. 新增 Odin 测试：连续切换 3 个会话、开关各 pane、断线重连后，未退订的订阅数与预期一致；旧会话迟到的 `snap` 不改变当前界面。
2. Changes 默认只含未提交改动，与 `git status` 一致；切到 `Branch` 后与经典模式一致。
3. 用真实项目打开 Files、Changes、Terminals、Session Info、Home、Plugins，内容与经典模式一致。
4. 停用再启用一个插件并 Apply，经典模式显示相同结果。
5. 在任一套界面切换语言，另一套随即使用同一语言；重启后保持不变；选"系统语言"后跟随系统。
6. 统一验证命令全绿。

---

## 6. S3：协议扩展

**目标**：把 M2 需要的数据面一次定稿，并第一次对着真实的上游服务端跑测试。本轮不做界面，唯一的例外是历史里新出现的"已过期 / 已关闭"，不能显示成"已拒绝"。

### S3-0 前置核对（已完成，2026-12-24）

- [x] **D4 的前提不成立，本轮不执行。** 官方 macOS 客户端目前是 1.10.0，内置的包名已经是 `@earendil-works/pi-roam`，也带 `vcs` 插件。把现有插件放到这个版本的包上，类型检查、34 项测试与 `plugin check` 全部通过。此时收紧到 `>=1.11.0`，会让用官方 macOS 客户端的人装不上插件。保留 `>=1.10.0 <1.12.0` 与 `COMPAT_P4_PREFIX`，用户已于 2026-12-24 确认保留。
- [x] **`othersCanSend` 没有上游来源**，不加该字段，`Chat` 入口保持现状。
- [x] **运行版本读不到。** `ServerRuntime` 没有公开版本，`package.json` 也没有导出。`hello.p4` 继续是常量，在 `protocol.md` 注明它是面向的版本范围。
- [x] **可以用官方测试包起真实的 Pi。** `@earendil-works/pi-roam/v1/testing` 的 `testServer` 在测试进程里启动真正的服务端、会话 worker 与一个脚本化的模型，约 0.7 秒就绪，数据与主目录都在临时目录。S3 完成标准里的"对真实 Pi 逐个调用一次"改用它自动执行。

### S3-1 协议定稿

- [x] `docs/protocol.md` §2.5。与原计划的差别：
  - 排队消息放在单独的 `queue` 列表，不给条目加 `queued`：协议没有删除条目的操作，撤回后条目会留在界面上。
  - `inbox.list` 不加 `type` 与 `place`，它们就是已有的 `kind` 与 `sessionTitle`。
  - 新增 `runError`：真实 Pi 上会话没有模型时运行会直接失败，只有一个 `failed` 说明不了原因。

### S3-2 插件与真实 Pi 修复

用真实 Pi 扫一遍现有主题与方法，发现两处 mock 测不出的错误，都会影响用户：

- [x] **O1 从 Odin 新建的会话可能没有模型，首条消息直接失败**（复现）— `plugin/stream.ts`
  - 现状：新建会话时取第一个可用模型，但没有等上游读完模型列表（`SessionModels.complete`）。没有别的页面持有该列表时拿到的是空列表，会话不带模型，运行以 `no_model` 失败。
  - 改为等 `complete` 之后再取，最多 5 秒。`session.info` 的上下文窗口与 Provider 的模型数用同一个读取函数。
- [x] **O2 Providers 画板在真实 Pi 上永远显示"不可用"**（复现）— `plugin/stream.ts`
  - 现状：用空 id 代表根工作区。上游只有 `Workspace`、`SelectionList`、`ThingsList` 接受这种写法，`ManagedThingsList` 与 `SessionModels` 返回 `forbidden`，于是 `providers` 被省略，`things` 为空，所有者也一样。
  - 先取得根工作区的真实 id 再使用。
- [x] **O3 真实 Pi 测试** — `plugin/test/live-pi.ts`、`plugin/test/live.test.ts`
  - 每个主题收到一次正确的首个 `snap`，每个方法至少成功调用一次；`inbox.undo` 只核对固定错误。
  - O1、O2 与 S3 的全部新增字段都在这里核对，权限不足用只读用户验证。
- [x] **P1 协议类型与校验** — `plugin/protocol.ts`：§2.5 的类型、参数校验、`set_queue` 与 `runError` 的差量。
- [x] **P2 主题** — `plugin/stream.ts`：`models.list`，以及 `transcript.entries`、`inbox.list`、`session.info`、`hello` 的新字段。
- [x] **P3 方法** — `plugin/stream.ts`：`transcript.withdraw`、`session.set_model`、`session.compact`、`sessions.rename`。

**结果（2026-12-24）**：插件测试 42 / 42，其中 8 项对着真实 Pi 运行（`test/live.test.ts`，约 8 秒）；同一套测试在 1.10.0 的包上也是 42 / 42。新增 4 份 fixture，由真实 Pi 生成：`models.list.json`、`transcript.entries.queue.json`、`transcript.entries.failed.json`、`inbox.list.closed.json`。

### S3-3 Odin 解析与 S3-2 修复

审查 S3-2 时发现 R1–R3，与 Q1–Q4 一起做。先做 R1、R2，再做 Q1 → Q4。

- [x] **R1 旧的读取结果会覆盖新的**（读代码发现）— `plugin/stream.ts`
  - 现状：读模型列表最多等 5 秒（`readOfferedModels`）。`session.info` 的 `refreshModelFacts`、`models.list` 的 `refreshRows`、`settings.overview` 的 `refreshProviderModelCounts` 都可能同时跑两次，先发出的后返回时，会用旧模型的上下文窗口、计费方式或列表盖掉新的。
  - 每处只采用最后一次发起的读取。切换模型后，新值读到之前省略 `tokensLimit` 与 `billing`，不能把上一个模型的数字配给新模型。
- [x] **R2 Session Info 首屏最多晚 5 秒**（读代码发现，S3-2 引入）— `plugin/stream.ts`
  - 现状：首个 `snap` 等 `refreshModelFacts` 完成才发。Provider 读得慢时整个面板一直是"加载中"。
  - 首个 `snap` 不等模型信息，读到后用 `replace_session_info` 补上。`models.list` 保持 `protocol.md` 写的"最多等 5 秒"。
- [x] **R3 插件侧补测试** — `plugin/test/`
  - 四个新方法的参数校验，边界值包括 `item: 0`、负数、小数，`title` 200 与 201 个字符，空白 `instructions`，不认识的 `thinking`。
  - `set_queue` 与 `runError` 的差量：增加、删除、内容不变时不发；送达时先 `upsert_entry`，后 `set_queue`；运行恢复后的 `set_run` 不带 `runError`。
  - `models.list` 与四个新方法的引用释放：成功、被拒绝、订阅中途取消、`complete` 一直为 `false`。
  - R1、R2 各一个能在修复前失败的测试。
- [x] **Q1 解析与存储** — `proto/stream.odin`
  - `protocol.md` §2.5 的全部字段与两个新 op：`models.list` 的 `snap` 与 `replace_models`、`transcript.entries` 的 `queue` / `set_queue` / `runError` / `author`、`inbox.list` 与 `session.info` 的新字段、`hello` 的 `userName`。
  - 缺省就是"没有"：`snap` 不带 `queue` 等于空列表，`set_run` 不带 `runError` 等于清除，`replace_models` 不带 `state`、`partial` 等于清除。`contextTokens` 省略与 `0` 要能区分，`current: null` 与读不到要能区分，`canAnswer` 省略与 `false` 要能区分。
  - 不认识的 `thinking`、`outcome`、`closedWhy`、`reason`、`billing` 原样保留，不归到默认值。
  - 换会话时清空排队消息、失败原因与模型列表；断线与同参数重订时保留（沿用 N3 的规则）。
- [x] **Q2 请求构造** — `proto/stream.odin`
  - `transcript.withdraw`、`session.set_model`、`session.compact`、`sessions.rename` 与 `models.list` 的订阅帧。文字按 JSON 转义，`instructions` 为空时不发该字段。
  - 四个方法各有自己的 `Pending_Call_Kind`，记下目标会话；`transcript.withdraw` 还要记下 `item`。成功与失败的事件都带上类型、会话与原因；撤回成功时带回 `result` 与 `text`。
  - 结果只表示服务端已接受，不直接改 store：队列、模型与标题都等对应 topic 的推送。
  - 本轮不加按钮、菜单或快捷键。
- [x] **Q3 订阅推导** — `subscriptions.odin`
  - `models.list` 在 Coding 画面有当前会话时需要，参数是会话；加入 `ALL_TOPICS`，**不加入** `ENABLED_TOPICS`，等 S4-A 的菜单接上再开。测试覆盖：默认不发送、打开后换会话重订、离开后退订。
- [x] **Q4 历史里的过期与关闭** — `board_inbox.odin`、`i18n-tokens.json`
  - 有 `outcome` 时以它为准：`expired` 显示"已过期"，`closed` 显示"已关闭"，都用中性颜色，不出现"已批准""已答复"或"已拒绝"。详情里写明关闭原因（`withdrawn`、`asker-gone`、`place-gone`），不认识的原因不显示。
  - 没有 `outcome`（旧插件）时沿用 `decision`。两者都没有或 `outcome` 不认识时只显示中性的原值，不猜结果。
  - 列表行与详情共用一个判断过程，无障碍标签同步。截图增加过期与关闭两种状态，中英文各一套。

### S3 收尾：S3-3 修复

审查 `a0823f5` 时发现下列问题。Odin 部分没有发现问题；1.10.0 的包上插件测试 47 / 47，真实 Pi 测试连跑 6 次没有偶发失败。

- [x] **T1 只改思考档位，上下文窗口与计费方式也会闪没**（真实 Pi 上复现，R1 引入）— `plugin/stream.ts`
  - 现状：`refreshModelFacts` 每次都先清空 `tokensLimit` 与 `billing`。同一个模型从 `low` 改到 `high` 时，界面依次收到 `128000` → 省略 → `128000`。
  - 只有 `provider` 或 `model` 变了才清空。没变时保留原值，也不重新读取。
- [x] **T2 `models.list` 首个 `snap` 可能是空的**（mock 复现）— `plugin/stream.ts`
  - 现状：首次读取还在等 `complete` 时，`listed` 一变就会发起第二次读取，第一次的结果按 R1 被丢弃，首个 `snap` 于是带着空列表和 `partial: true` 发出，第二次读完才补上。
  - 首个 `snap` 用最新一次读取的结果。从订阅开始算总共最多等 5 秒，不能因为重新读取又多等 5 秒；到时间就发已经读到的行。
- [x] **T3 一个 Provider 没读完，其他模型的上下文窗口也跟着晚 5 秒**（读代码发现）— `plugin/stream.ts`
  - 现状：`readContextWindow` 一律先等 `complete`。上游在 `complete` 为 `false` 时仍会给出之前已列出的 Provider。
  - 先直接读一次，找到当前模型就用；找不到再等 `complete` 后重读。`sessions.create` 选默认模型仍然要等。
- [x] **T4 `item` 的下限与上游不一致** — `docs/protocol.md`、`plugin/protocol.ts`
  - 上游 `Withdraw` 是 `int({ min: 1 })`，插件放行了 `0`，由上游以 `invalid` 拒绝。改为 `item` 至少为 1，否则返回 `invalid_params`。
- [x] **T5 测试与整理** — `plugin/test/`、`odin/tools/visual_review/`、`docs/i18n-tokens.json`
  - T1–T4 各有一个修复前会失败的测试；T1 另在 `live.test.ts` 里核对一次。
  - R3 的"订阅中途取消"没有断言结果（`void mCancelled`），补上：取消后不再发 `snap` 或 `ops`。
  - 截图 38、39 直接改了 `store.topics` 的状态来清掉前面场景留下的错误，改为发一帧新的 `snap`。
  - 三个新的 `inbox.*` 键移到 `inbox` 区域里，与同区域的键放在一起。

### 说明

- **审批没有命令、路径或 `once / session / always` 范围。** 上游的请求声明只有 `question`、`elevation`、`thing`、MCP `sign-in`，以及已停用的 `role`。`question` 的选项是 2–10 个字符串，服务端校验答案必须是其中之一，没有多选，也没有附加说明。
- **`contextTokens` 是复制的算法**，来源见 `protocol.md`，升级上游时要核对。
- **断线会清掉等待中的 `session.compact`。** 压缩可能仍在服务端进行。S4-A 重连后不能说"已完成"或"失败"，以对话里的压缩条目为准。
- **停止运行会退回排队消息。** 上游把调用者自己排队的消息退回来，隐藏的经典模式输入框会把它们收进草稿。S4-C 做撤回时要考虑这一点，避免两边各留一份。

**完成标准**
1. 两端测试读取同一组 fixture。
2. 每个新增方法都有权限不足与参数错误的测试。
3. 每个新增方法与字段都在真实 Pi（`testServer`）上核对过。
4. 同一套插件测试在 1.10.0 的包上也通过。
5. 统一验证命令全绿。

---

## 7. S4：控制面 UI

**目标**：切模型、回答提问、管理排队消息都不用切到经典模式。

按 [`workflow.md`](workflow.md) 依次做：S4-A → S4-B → S4-C → 收尾。每轮的修复要求来自上一轮的审查，写在小节最前面。

**各轮共用的规则**
- 方法的 `result` 只表示服务端已接受。选中态、队列与标题都等 topic 推送后才变，不能提前改 store。
- 失败时原样显示后端给的原因。断线后不能把没有结果的操作说成成功或失败。
- 每个操作在发起时记下会话 id。结果回来时如果已经切到别的会话，不影响当前会话的状态。
- 没有后端的控件不显示：`This device`、附件、提及、`补充说明`。
- 只读用户（`canSet`、`canAnswer`、`mine` 为 `false`）看得到内容，看不到可点的操作。

### S4-A 模型、压缩、改名与 S3 遗留

文件：`plugin/stream.ts`（只有 U1）、`subscriptions.odin`、`engine.odin`、`ui/menu.odin`、`ui/shell.odin`、`ui/board_coding.odin`、`i18n-tokens.json`、`odin/tools/visual_review/`。协议不变。

- [x] **U1 S3 收尾遗留**（读代码发现，目前走不到）— `plugin/stream.ts`
  - `subscribeModelsList` 等 `complete` 的 `Promise` 里，提前结束的分支会在 `const timer` 声明之前调用 `finish()`，一旦走到就抛 `ReferenceError`。外层已有同样的判断，删掉这个分支即可。`settings.apply_plugins` 等 `ApplyRecord` 的地方是同样的写法，一起改。
- [x] **A1 开启 `models.list`** — `subscriptions.odin`
  - 加入 `ENABLED_TOPICS`，两处断言"默认不发送"的测试改为默认发送。换会话重订、离开 Coding 退订的行为不变。
- [x] **A2 Composer 底栏** — `board_coding.odin`，对照 `Composer` 画板，整页看 `Main` 与 `WinMain`
  - 对话页的输入框卡片下方加一行：模型、思考级别。Start 页不加，`sessions.create` 不能选模型。
  - 模型显示 `providers` 里对应的名称；列表里没有当前模型时显示模型 id。`current` 为 `null` 时显示 `composer.no_model`。
  - 思考级别只在当前模型 `reasoning` 为 `true` 或列表里找不到该模型时显示（与上游 `levelsShown` 一致）。
  - 还没有首个 `snap` 时不显示文字，但保留行高，避免跳动。`unavailable` 或订阅失败时显示不可点的灰字，原因放进无障碍描述。
  - `canSet` 为 `false` 时只显示文字，没有箭头，也不能点。
  - 上下文用量与费用本轮不做：只有 `session.info` 有这些数据，而它每次变化都会重发整个 Trace 与提示词，不适合常驻订阅。留给 S6，见 S6。
- [x] **A3 模型与思考级别下拉框** — `menu.odin`，对照 `Dropdown` 画板
  - 行内容是模型名与右侧的上下文窗口（`1M`、`272K`），当前项打勾。Provider 多于一个时按 Provider 分组，组名用 `providerName`。思考级别是上游的 7 档，不认识的当前值原样显示。
  - 列表最高 320 dp，也不超出窗口；超出时可以滚动，打开时滚到当前项。
  - 打开时方向键移动高亮，`Enter` 选择，`Esc` 关闭，这些键不再传给 Composer。所有下拉框一起生效。
  - `partial` 为 `true` 时列表末尾显示"仍在读取"，不能显示"没有模型"。读完仍为空时显示 `settings.providers.empty`，并提供打开设置的一项。
  - 打开期间收到 `replace_models` 时更新列表，不关闭，也不丢失高亮的那一项。
- [x] **A4 切换** — `shell.odin`
  - 选模型时沿用当前的思考级别，没有时用 `medium`（与上游 `ModelPicker` 一致）；选级别时模型不变。选中的就是当前值时只关闭，不发请求。
  - 等结果期间两个触发器都不能再点。收到结果、出错或断线后恢复。出错时提示后端原因。
- [x] **A5 命令面板与会话菜单** — `menu.odin`、`shell.odin`
  - 命令面板增加四项，各是一个子页：更换模型、思考级别、压缩上下文、重命名会话。只在 Coding 页有当前会话时出现；没有权限改模型时不出现前两项，模型不支持思考时不出现第二项。
  - 压缩：输入的文字就是给摘要的要求，不是筛选词。没有输入时列出"立即压缩"，有输入时列出"按以下要求压缩：…"。
  - 重命名：打开时填入当前标题，可以直接改。去掉首尾空白后为空、与原标题相同或超过 200 个字符（按 JavaScript 的 `length` 计）时不能提交。会话右键菜单也加"重命名…"，打开同一个子页，对象是被点的那个会话，可以不是当前会话。
  - 子页打开时记下会话 id，执行时用它。
  - 输入法组字时按 `Enter` 不能执行。选中项始终滚动到可见范围内。
- [x] **A6 压缩状态** — `shell.odin`、`board_coding.odin`
  - 等 `session.compact` 返回期间，在输入框上方显示 `composer.compact.compacting`，换到别的会话时不显示，切回来仍然显示。静止时不请求帧。
  - 失败时提示后端原因，例如"没有可压缩的内容"。断线后去掉该提示，不说成功或失败。成功时不另外提示，对话里会出现压缩条目。
- [x] **A7 运行失败的原因** — `board_coding.odin`
  - `transcript_run_error` 已经解析，但界面还没有用到，用户只看到停止了。在对话末尾显示"失败"与 `detail`，没有 `detail` 时显示 `reason`。下一次运行开始后消失。
- [x] **A8 测试与截图**
  - A2–A7 的每条规则都有测试，尤其是：结果返回时已经换了会话；等待期间断线；打开下拉框时列表变化；级别超出 7 档；200 与 201 个字符，包括 emoji；组字期间的 `Enter`。
  - 插件的真实 Pi 测试补一项：切换模型后发一条消息，确认这次运行由新模型执行。
  - 截图：底栏（正常、无模型、只读）、模型下拉框（两个 Provider、超过 320 dp）、思考级别下拉框、四个子页、正在压缩、运行失败。中英文各一套，并抽查 Windows 外壳与浅色主题。

### S4-B Inbox 作答与 S4-A 修复

文件：`plugin/protocol.ts`、`plugin/stream.ts`、`proto/stream.odin`、`ui/shell.odin`、`ui/menu.odin`、`ui/board_inbox.odin`、`ui/board_coding.odin`、`ui/core.odin`、`ui/layout.odin`、`engine.odin`、`i18n-tokens.json`、`odin/tools/visual_review/`。请求卡片放进新文件 `ui/request_card.odin`，新测试放进 `s4b_test.odin`。协议只加 `history[]` 的可选字段，见 [`protocol.md`](protocol.md) §2.5。

#### 先修 S4-A（审查 `c467f6d`，V1–V7 均已复现）

- [x] **V1 命令面板的会话子页在换会话后没有关闭** — `shell_on_route_or_session_changed`
  - 复现：在 A 打开"更换模型"，会话换成 B，列表变成 B 的模型，选中后却发给 A：`session.set_model { session: A, provider: <B 的>, … }`。
  - 会话或路由变化时，四个会话子页像下拉框一样关闭。从右键菜单给另一个会话改名时，该会话还在列表里就保持打开。执行时再核对一次：模型列表所属的会话与目标会话不同就不发送。
- [x] **V2 鼠标停在某一行上时，方向键不起作用** — `dropdown_build_ui`、`palette_build_ui`
  - 每帧都把高亮改回鼠标所在的行。只有鼠标真的移动了，悬停才能改变高亮。列表自己滚动、内容更新都不算移动。命令面板原来就有这个问题，一起修。
- [x] **V3 其他会话的操作失败时没有任何提示** — `shell_handle_call_error`
  - 在 A 切换模型或压缩，换到 B 后失败，用户在 B 和回到 A 都看不到。这是 S4-A 的任务定义写错了，不是实现问题。
  - 改为提示时带上会话名：`{会话标题}：{后端原因}`。B 的状态仍然不变。断言"不提示"的测试跟着改。
- [x] **V4 断线后底栏消失** — `build_composer_widget`
  - 断线到重连后的第一份 `snap` 之间，底栏变成空白。已有数据时继续显示，不可点（`store_topic_showable`）。
- [x] **V5 下拉框打开时权限或模型变了，仍能选并发出请求** — `dropdown_refresh_models`
  - `canSet` 变为 `false`、列表变为 `unavailable`，或当前模型不再支持思考时，关闭对应的下拉框与命令面板子页。
- [x] **V6 切换未完成时，从命令面板再选一次会静默失败** — `execute_menu_action`
  - 面板关闭，没有请求，也没有提示。等待期间，面板里的"更换模型"与"思考级别"显示为不可用，子页里的行也不能选。
- [x] **V7 粘贴多行文字到重命名框，换行会进入标题** — `shell_insert_text`、`shell_ime_commit`
  - 单行输入框（命令面板、菜单搜索、B2 的答复框）把 `\r\n`、`\n`、`\r` 各换成一个空格。Composer 不变。
- [x] **V8 无障碍"按下"对大部分按钮无效**（读代码发现）— `shell_handle_a11y_action`、`ui_export_a11y_tree`
  - 只认识固定编号，自动编号的节点（模型触发器、下拉框的行，以及本轮所有新按钮）按下后什么都不发生。
  - 自动编号由 `box.key` 得出，是稳定的。按下时找到对应的 box，在下一帧产生一次与鼠标点击相同的 `clicked`，不另写一套动作。box 已不存在、不可用，或被弹层、对话框挡住时忽略。固定编号的行为不变。
  - 模型与思考级别触发器的名称改为"模型：…"与"思考级别：…"，用现有的 `status.model_changed`、`status.thinking_changed`。
- [x] **V9 小问题**：`composer.models_unavailable` 的中文改为"模型列表不可用"；删掉 `shell_handle_call_result` 里没有用到的 `active_session_id` 参数。

#### Inbox 作答

已经定下来的做法，不再讨论：
- 设计稿里的"补充说明"与选项的第二行说明没有后端，不做。稿子里第一个选项是选中的，实际**不预选**。
- `InboxConversation` 那种嵌在 Inbox 里的对话视图不做，"在会话中打开"直接去会话页。
- 答复框本轮是单行，随 S6 一起改成多行。
- 术语用"答复"，与上游一致：`inbox.question.placeholder` 改为"你的答复"，`inbox.answered_by`、`inbox.declined_by` 改为"{name} 已答复"、"{name} 已拒绝"。

- [x] **B1 历史记录说明谁怎么处理的** — `plugin/protocol.ts`、`plugin/stream.ts`、`proto/stream.odin`
  - `history[]` 增加 `why?`、`asker?`、`by?`、`answer?`、`anchor?`，规则见 `protocol.md` §2.5，与上游 `settledOf`（`src/things/use-request.ts`）一致。`sameInboxHistoryItem` 一起比较这些字段。
  - 两份 `inbox.list*.json` fixture 都带上新字段，其中 `inbox.list.closed.json` 由真实 Pi 生成。
- [x] **B2 请求卡片与答复** — 新文件 `ui/request_card.odin`，对照 `RequestCard`
  - 一个过程画出请求内容与操作，Inbox 详情与对话共用。答复的草稿、选中项、发送状态按请求 id 保存在 `Shell` 里，两处看到的是同一份；换请求、换页面再回来仍在，请求结束后释放。
  - 内容：提问者 `asker`、问题、理由 `why`（与标题相同就不重复显示）。
  - `question` 有 `choices` 时单选，去掉重复项。记的是选中的文字，不是序号；`choices` 更新后没有这一项就取消选中。没有 `choices` 时是答复框，支持中文输入法、选择、复制、粘贴。
  - 答复框与 Composer 共用同一套文字编辑按键处理，不再复制第三份。
  - "提交"在没有选、只有空白、超过 4000 个字符（JavaScript 的 `length`）时不能点；超长时说明原因。文字原样发送，不去首尾空白。
  - 其他类型不解析 `input`，只有"拒绝"与"在经典模式中处理"。
  - `canAnswer` 为 `false` 时只有内容，没有提交、拒绝和经典模式按钮，列表行上的快捷拒绝也不出现。
- [x] **B3 提交** — `shell.odin`
  - 用现有的 `build_call_inbox_respond(…, "approve", 文字)`，自己记录 `call_id → 请求 id`。不同的请求可以同时提交，同一个请求只能有一个在途。
  - 等结果期间显示"正在提交…"，选项、答复框与"拒绝"都不能操作。收到结果后保持这个样子，直到请求离开等待列表，或收到它自己的更新，或重连后的第一份 `snap`。
  - 出错时恢复可编辑，保留草稿，在卡片里显示后端的原因。请求已经被别人处理时，以随后的列表为准。
  - 等待期间断线：显示"未确认是否送达"，不能说成功或失败。重连后的 `snap` 里请求还在，就恢复可编辑并保留草稿；不在了就按已处理显示。
  - 与延迟拒绝不冲突：5 秒内的拒绝未发出时只显示"撤销"；提交在途时不能拒绝。`shell_handle_call_result` 目前把"`decline.call_id` 为空时的任何 `Inbox_Respond` 结果"当作拒绝成功，要改为只认 `decision` 为 `reject` 的，否则答复成功会提示"已拒绝"。
- [x] **B4 输入焦点**
  - `Active_Text_Target` 增加答复框。点击答复框得到焦点，点击 Composer、按 `Esc`、换请求、换页面或请求结束时失去焦点，同时结束未完成的输入法组字。新请求到达时不能抢走 Composer 的焦点。
  - 答复框有焦点时 `J`、`K` 是文字，没有焦点时仍然切换请求。
  - `Enter` 等于点击"提交"，不能提交时什么都不做。输入法候选框跟随光标。静止时不请求帧。
- [x] **B5 五种状态** — `board_inbox.odin`，对照 `InboxHistory`、`SettledRequest`
  - 等待、已答复（其他类型为"已批准"）、已拒绝、已过期、已关闭。下面一行说明经过：有 `by` 与 `answer` 时"{name} 答复：{answer}"，只有 `by` 时"{name} 已答复"或"{name} 已拒绝"，只有 `answer` 时显示答复本身，关闭时显示原因。没有数据就不显示这一行，不猜是谁。其他类型有 `by` 时不能写"已答复"，只显示状态与名字。
  - 正在看的请求被处理后（自己答的，或在别处处理的），详情就地变成处理后的样子，不跳到下一条，也不变成"请选择"。
- [x] **B6 对话里的卡片** — `build_chat_pane`，对照 `Main`、`SettledRequest`
  - `anchor.session` 是当前会话的请求，紧跟在 `entryId` 对应的条目之后。`anchor.conversation` 与 `transcript_conv` 不同（子 Agent 的提问），或找不到条目时，放在对话末尾。只比较 `entryId` 不够，不同对话的条目编号会重复。
  - 等待中的用 B2 的卡片，可以直接答复。已处理的用 `SettledRequest` 的两行样式；它找不到条目时不显示。
  - 会话有等待中的请求但还没有任何条目时，卡片也要显示。
- [x] **B7 在会话中打开** — `board_inbox.odin`、`shell.odin`
  - Inbox 详情与历史都有。打开 `anchor.session` 后滚动到该条目，条目在可见范围的上部。对话还没读到时先记住目标，读到后滚动一次；找不到条目就滚到末尾。用户先滚动了，或又换了会话，就放弃。没有 `anchor` 时与现在一样，只打开会话。
- [x] **B8 测试与截图**
  - V1–V8 各有回归测试，先确认在修复前会失败。
  - B2–B7 的每条规则都有测试，尤其是：两个请求同时提交且结果乱序；提交期间断线，重连后请求还在与不在两种情况；别人先答了；5 秒内拒绝与提交互斥；组字期间按 `Enter`；4000 与 4001 个字符，包括 emoji；答复里有引号、反斜杠与首尾空格；子 Agent 的提问；`canAnswer` 变为 `false`。
  - 真实 Pi 测试：带选项与不带选项各答一次，从 Agent 下一次请求里核对收到的文字与提交的完全一致，不带选项的答复要含中文、emoji 与首尾空格。
  - 截图：单选未选、单选已选、自由答复、超长、提交中、提交失败、其他类型、只读、五种状态、对话中的等待与已处理卡片。中英文各一套，并抽查 Windows 外壳与浅色主题。
  - `honesty_test` 继续没有豁免。

### S4-C 排队与 S4-B 修复

文件：`plugin/protocol.ts`、`plugin/stream.ts`、`proto/stream.odin`、`ui/shell.odin`、`ui/request_card.odin`、`ui/board_inbox.odin`、`ui/board_coding.odin`、`engine.odin`、`i18n-tokens.json`、`odin/tools/visual_review/`。排队气泡放进新文件 `ui/queued_message.odin`，新测试放进 `s4c_test.odin`。协议只给 `transcript.stop` 的结果加可选字段，见 [`protocol.md`](protocol.md) §2.5。

#### 先修 S4-B（审查 `fc1708f`，W1–W7 与 W9 已复现，W8 来自截图）

- [x] **W1 输入法组字期间点"提交"，发出去的文字少了正在输入的部分** — `build_request_card`、`submit_composer`
  - 复现：答复框显示"保留qitian"（`qitian` 还在组字），点"提交"发出"保留"，组字内容丢失。Composer 的"发送"是同样的问题，早就有。
  - 正在组字的输入框，它的"提交"或"发送"不能点，鼠标、`Enter` 与无障碍"按下"都一样。组字结束后恢复。只看自己的输入框：在答复框里组字不影响 Composer 的按钮。
- [x] **W2 断线后同一张卡片说法矛盾** — `build_request_status_pill`、`build_inbox_waiting_row`
  - 提交途中断线，提示写"未确认是否送达"，状态标签却写"未发送"。详情、对话卡片与列表行的标签都改为"未确认"（新增文字键）。延迟拒绝的"未发送"是真的没发，保持不变。
- [x] **W3 一直停在"正在提交…"** — `shell_handle_call_result`、`shell_on_inbox_updated`
  - 复现：答复发出后，该请求的更新（例如 `canAnswer` 变为 `false`）先到，`result` 后到。指纹在收到结果时才记，把更新后的样子当成了原样，之后不会再有更新来解除。
  - 指纹在发送时记。收到结果时请求已经变过，就直接恢复。`canAnswer` 为 `false` 的请求任何时候都不显示"正在提交…"。
- [x] **W4 打开再关闭命令面板后，答复框的焦点丢了** — `shell_sync_answer_focus`、`shell_sync_composer_visibility`
  - 复现：在对话的卡片里输入答复，按 `⌘K` 再按 `Esc`，继续打字进了 Composer。
  - 命令面板、菜单、下拉框、对话框关闭后，焦点回到打开前的那个输入框。请求已经不在、不能再答，或页面换了，就不恢复，也不把焦点交给 Composer。
- [x] **W5 "在会话中打开"有时停在对话开头** — `shell_open_inbox_item_in_session`
  - `anchor` 没有 `entryId` 时不滚动，而等待中的卡片在末尾。改为滚动到末尾，其余规则与 B7 相同（没读到就先记着，用户先滚动或换会话就放弃）。
- [x] **W6 失败提示没有说是哪个会话** — `shell_session_error_toast`
  - 人在 Inbox 或首页时，`active_session_id` 仍是上一个会话，提示里就没有会话名。改为：只要当前显示的不是该会话的页面，就带上会话名。
- [x] **W7 无障碍"聚焦"对答复框无效** — `shell_handle_a11y_action`
  - "按下"有效，"聚焦"什么都不发生。自动编号的输入框收到"聚焦"时与 Composer 一样得到焦点；按钮收到"聚焦"不触发点击。
- [x] **W8 与设计稿不一致** — `request_card.odin`，对照 `RequestCard`、`ElevationRequest`、`Main`
  - "拒绝"是普通的无底色按钮：文字用正文颜色，没有图标、没有红色，高 34、圆角 7。
  - 对话卡片标题行右侧的状态是右对齐的灰色普通文字，不是黄色标签。Inbox 里仍用标签。
  - 单行文字没有垂直居中，比旁边的单选圈、图标约高 3 px，输入框与提示条里也一样。原因多半是 `.Text_Wrap` 的行高与图标高度不同，改在共用的地方，不逐处加偏移。
- [x] **W9 小问题** — `board_inbox.odin`、`board_coding.odin`
  - 离开 Inbox 再回来，仍选着已经处理完的那条，标题计数是"0 / 0"。重新进入时选中第一条等待中的请求；停留期间就地变成已处理的仍然不跳走，此时不显示计数。
  - 对话每帧为每个条目把全部请求比较一遍，2,000 条对话每帧多约 1.4 ms（调试版）。先挑出属于当前会话的请求，没有就跳过。

#### 排队消息

已经定下来的做法，不再讨论：
- **`编辑` 与 `取消` 都把文字放回输入框**，与上游一致（`rows/live-rows.tsx` 的 `OwnQueued`：取消也不丢掉写好的内容）。所以两个按钮走同一个过程，名称不同。
- 别人的消息只看得到，没有按钮。不做拖动排序，也不做原地编辑，上游没有这两种能力。
- 对话自动贴底滚动属于 S5，本轮不做。

- [x] **C1 停止时先撤回自己的排队消息** — `plugin/protocol.ts`、`plugin/stream.ts`、`proto/stream.odin`
  - 现状：上游停止运行时会撤回所有人排队的消息，由发送者的输入框取回（`ReturnsDoc`、`taken-back.ts`）。隐藏的经典模式输入框会先取走，放进它自己的草稿，原生界面的用户看不到，以为文字丢了。
  - 改为：`transcript.stop` 先确认有 `stop` 权限，再按排队顺序撤回调用者自己的消息，最后停止。撤回到的原文放进可选字段 `returned`。别人的消息不动，仍由上游退给本人。
  - 返回 `gone` 的跳过。单条撤回失败不影响停止，留给上游处理。没有 `send` 权限时直接停止，不带 `returned`。
  - 已经撤回了文字而停止失败时，不能用错误响应把文字丢掉：照常返回 `returned`，并带上 `stopError`。一条都没撤回时按原来的方式返回错误。
- [x] **C2 排队气泡** — `ui/queued_message.odin`、`build_chat_pane`，对照 `QueuedMessage`，整页看 `Main` 与 `WinMain`
  - 放在对话最末尾，在等待中的请求卡片与"失败"提示之后，按队列顺序。会话还没有条目时也要显示。
  - 样式按画板：右对齐，最宽 84%，灰色正文，换行保留；下面一行是时钟图标与 `composer.queued.steer` 或 `composer.queued.follow_up`。别人的消息在这行前面写名字："Pat · 待插话"；没有 `author` 就不写。
  - 自己的消息（`mine`）下方有"编辑"与"取消"。`text` 为空的（页面发来的内容）只有"取消"。未连接时两个按钮不可点。
  - 队列只跟随 `snap` 与 `set_queue` 变化，点了按钮不提前去掉气泡。控件的键用 `item`，不用序号，队列变化时不能点错对象。
- [x] **C3 编辑与取消** — `shell.odin`、`engine.odin`
  - 调用 `transcript.withdraw`。从点击到该条离开队列，这一条的两个按钮不可点；不同的消息可以同时撤回，结果可以乱序。
  - `withdrawn`：文字放回**该会话**的草稿，放在已有内容前面，各占一行，不覆盖任何内容；先后撤回的按撤回顺序排。复用 `Composer_Draft.restored`，上游的位置是"在所有退回的失败消息之前"（`draft.ts` 的 `takenBack`，`send` 为 0），而 `shell_record_failed_draft` 把 `send_seq` 为 0 当作"下一个编号"，要区分开。
  - 当前就在该会话时，Composer 得到焦点。结果回来时已经换到别的会话，就只写进原会话的草稿，不动当前输入框与焦点。Composer 正在组字时，放回文字不能丢掉或打断组字。
  - 结果里没有 `text` 时，用点击时记下的原文。
  - `gone`：提示 `composer.queued.gone`，草稿不变。失败：显示后端的原因，按钮恢复。人不在该会话时按 W6 带上会话名。
- [x] **C4 停止** — `shell.odin`、`board_coding.odin`
  - 三个入口（按钮、`Esc`、无障碍）改用同一个过程。同一会话的停止在途时不重复发送，按钮不可点。
  - `returned` 整组按顺序放回该会话的草稿，规则同 C3，但不移动焦点。`stopError` 有值时提示停止失败的原因。
- [x] **C5 等待结果时断线** — `shell.odin`
  - 没有结果就不知道是否撤回了。发起时记下会话、`item`、原文，以及这段原文在对话的用户条目里已出现的次数。
  - 该会话重连后的第一份 `snap` 到达时逐条判断：还在队列里，恢复按钮；不在队列里，而对话里多出了一条相同的用户消息，说明已经送达，不放回；两者都不是，把文字放回草稿，并提示"未确认是否撤回"（新增文字键）。宁可多一份，不能丢。
  - 期间换到别的会话时记录保留，等回到该会话再判断。
- [x] **C6 无障碍**
  - 每条排队消息是一个节点，名称包含状态、发送者与正文。两个按钮的名称带上正文开头，读屏时能分清是哪一条。"按下"走 V8 的方式。
- [x] **C7 测试与截图**
  - W1–W7、W9 各有回归测试，先确认在修复前会失败。
  - C1–C6 的每条规则都有测试，尤其是：已有草稿时撤回；连续撤回两条且结果乱序；撤回途中换会话；撤回途中队列变化；`gone`；组字期间放回；连按两次停止；`stopError`；C5 的三种情况；原文含引号、换行、首尾空格与 emoji。
  - 真实 Pi 测试：
    - 运行中发送 follow-up 再撤回，从 Agent 之后的全部请求里核对没有这段文字。
    - 自己排队两条、别人排队一条，然后停止：`returned` 是自己的两条且顺序正确；用上游契约读自己的 `AgentConversation.returned` 为空，别人的那条在对方的 `returned` 里。
  - 截图：自己的两种排队消息、别人的消息、撤回途中、长文字、与请求卡片同时出现、已有草稿时放回之后的输入框。中英文各一套，并抽查 Windows 外壳与浅色主题。W8 改动后的旧截图重新核对。
  - `honesty_test` 继续没有豁免。

### S4 收尾：S4-C 修复

文件：`ui/shell.odin`、`ui/request_card.odin`、`engine.odin`、`plugin/test/live.test.ts`。新测试放进 `s4d_test.odin`。协议、插件代码与界面样式不变。

以下都来自审查 `d52b2b1`，X1–X5 已用探针复现。

- [x] **X1 离开答复框后打的字丢了**（S4-C 引入）— `shell_active_text_target`、`shell_submit_inbox_answer`、`shell_handle_key`
  - 复现：在对话的卡片里提交答复，或按 `Esc` 离开答复框，接着打字，没有任何输入框收到。在 Inbox 答复后打开会话也一样。S4-C 之前这些字会进 Composer。原因是现在要求 `composer_focused` 为真，而这几条路径都没有把焦点交出去。
  - 分两种情况：
    - **用户自己离开**（提交、`Esc`、点选项）：Composer 可见就得到焦点；不可见就等它可见时得到（`composer_restore_focus`）。
    - **被动失去**（请求被别人处理、不能再答，包括弹层打开期间发生的）：不交给 Composer。用户可能正打到一半，随后的 `Enter` 会把半句话发给 Agent。W4 的这条测试保留。
- [x] **X2 点"停止"后断线，自己排队的消息丢了** — `shell_stop_session`、`shell_handle_transport_closed`
  - 复现：插件已经撤回了消息，结果还没回来就断线。重连后队列里没有，草稿里也没有，也没有提示。C5 只处理了单条撤回。
  - 停止时按 C5 记下该会话里自己的、`text` 不为空的排队消息，断线后走同一套判断与提示。收到结果或错误就丢弃这份记录。
  - 同一条消息既在单条撤回、又在停止的记录里时只判断一次，不能放回两份。多条放回时保持排队顺序。
- [x] **X3 撤回的结果抢走答复框的焦点** — `shell_put_back_draft`
  - 复现：点"编辑"后马上去答复框打字，结果回来时焦点跳到 Composer，正在组字的内容也丢了。
  - 结果回来时答复框有焦点，就只放回草稿，不动焦点与组字。其他情况仍按 C3 聚焦 Composer。
- [x] **X4 组字期间打开弹层，未完成的内容进了弹层的搜索框** — `palette_open`、`menu_open_quick` 的调用处
  - 复现：在 Composer 或答复框里组字时打开带搜索的菜单，或不经快捷键打开命令面板，随后上屏的文字进了搜索框。用 `⌘K` 打开时会清掉组字，没有这个问题。
  - 焦点从一个输入框换到另一个时，一律结束组字，在一处判断，不逐个入口处理。放回文字（C3）不算换输入框，组字要保留。
- [x] **X5 换页面后答复框仍有焦点** — `shell_on_route_or_session_changed`
  - 复现：在 Inbox 的答复框里打字，然后打开该会话，继续打的字进了对话里的同一张卡片，它可能在可见范围之外。反过来从会话到 Inbox 也一样。
  - B4 规定换页面就失去焦点。底层页面或会话变化时失去焦点，焦点按 X1 的"用户自己离开"处理；设置、账号这类盖在页面上的弹层不算换页面。
- [x] **X6 小问题**：`live.test.ts` 的 "carries a question whole…" 里有一行重复的 `assert.ok(conv.view !== undefined, …)`，删掉一行。
- [x] **X7 测试**：X1–X5 各有回归测试，先确认在修复前会失败。X1 要覆盖每条离开路径，以及失去焦点后按 `Enter` 不发送；X2 要覆盖 C5 的三种情况、与单条撤回重叠、换会话。

### S4 收尾二：X 系列审查

文件：`ui/shell.odin`、`engine.odin`。新测试放进 `s4d_test.odin`。

来自审查 `7eea7fc`，都已用探针复现，并与 `fc1708f` 对比确认是 S4-C 引入的。

- [x] **Y1 切到别的程序时，Composer 里没选完的拼音丢了** — `shell_active_text_target`、`view_set_focus`、`shell_sync_ime_target`
  - 复现：Composer 组字期间窗口失去焦点，再收到上屏的文字，结果是 `abc`；`fc1708f` 与现在的答复框都是 `ab拼c`。macOS 宿主先发失去焦点，AppKit 再让输入法上屏，这次上屏被丢掉。
  - 窗口失去焦点不算换输入框：组字保留，此时上屏的文字进原来的输入框，Composer 与答复框一致。窗口重新获得焦点后继续输入。Windows 宿主会先主动取消组字，行为不变。
- [x] **Y2 被动失去焦点后换会话，打字没有反应** — `shell_on_route_or_session_changed`
  - 复现：正在答复时请求被别人处理，然后打开另一个会话打字，没有输入框收到，要点一下 Composer 才行。
  - "被动失去后不交给 Composer"只管当前页面。用户换到别的页面或会话之后，Composer 可见就得到焦点，不可见就等可见时得到。在原页面上仍按 X1，切换窗口、开关弹层都不算换页面。
- [x] **Y3 测试**：Y1、Y2 各有回归测试，先确认在修复前会失败；X1、X4 的现有断言不变。

**完成标准**
1. 切换模型后，经典模式显示相同模型，下一次运行确由新模型执行。
2. Agent 分别提出带选项和不带选项的问题，原生作答后 Agent 收到的文字与所选完全一致。
3. 运行中发送 follow-up 再撤回，Agent 收不到该消息。

三条先用真实 Pi 测试自动核对，经典模式里的显示留到真机验收。

---

## 8. S5–S7：MVP 体验

三个迭代在 S2 之后可并行，也可与 S3、S4 并行。共享文件的分工：

| 文件 | 归属 |
| :--- | :--- |
| `odin/src/ui/widgets.odin` | S6。S5 的选区写在新文件里 |
| `odin/src/ui/board_coding.odin` | S4 完成后、S5 开工前拆成 `board_chat.odin`（S5、S6）与 `board_review.odin`（S7），拆分单独合并，不带行为改动 |

### S5 阅读体验

文件：新增 `odin/src/ui/markdown.odin`、`odin/src/ui/selection.odin`；`board_chat.odin`

- [x] 标题、段落、列表、引用、分隔线、围栏代码块；加粗、斜体、行内代码、链接。
- [x] 代码块带语言标签与复制按钮；未闭合时按代码显示，不闪烁。
- [x] 链接经 `host.open_external` 打开，只放行 `http`、`https`、`mailto`。该回调双端已实现，Odin 尚未调用过。
- [x] 正文、代码与 Diff 支持拖选、双击选词、`Ctrl/Cmd+C`。
- [x] 在底部时跟随新内容；上滚后停止跟随，显示"回到底部"。

S5 分五轮：S5-A 拆分文件，S5-B Markdown，S5-C 贴底跟随与表格，S5-D 选区与复制，S5-E 收尾。

#### S5-A 拆分 `board_coding.odin`

只搬移代码，不改任何行为。这一轮单独提交，不带其他改动。

- [x] **A1 拆分** — `odin/src/ui/board_coding.odin`
  - `board_chat.odin`：`anchor_matches_transcript_entry`、`build_chat_pane`、`build_composer_widget`、`build_quoted_reply`、`build_transcript_entry_box`。
  - `board_review.odin`：`changes_status_badge`、`strip_trailing_sep`、`files_can_go_up`、`files_parent_path`、`format_file_size`、`build_changes_pane`、`build_files_pane`、`build_code_line`。
  - `board_coding.odin` 保留两边共用的 `build_pane_state_view`、`build_pane_notice_banner`，以及 `build_terminals_pane`、`build_summary_pane`、`build_session_settings_pane`。
  - 过程正文逐字搬移，不改名、不改顺序、不顺手整理。每个文件的开头注释只说自己的内容，`import` 只留用到的。
  - `build_composer_widget` 仍归 S6 改，S5 不动它的行为。
- [x] **A2 文档** — 附录 D 里 `board_coding.odin` 的四行改成拆分后的文件名：对话在 `board_chat.odin`，审阅在 `board_review.odin`，其余两行不变。
- [x] **A3 验收**：`visual-review` 的全部 PNG 与拆分前逐字节相同；单测数量不变。

#### S5-B Markdown

文件：新增 `ui/markdown.odin`（解析、排版、绘制）与 `odin/src/s5b_test.odin`；`ui/board_chat.odin`、`ui/shell.odin`、`ui/core.odin`、`ui/layout.odin`、`ui/draw_list.odin`、`gpu/font.odin`、`proto/stream.odin`、`engine.odin`、`odin/tools/visual_review/main.odin`

上游用 `@earendil-works/elanor-markdown` 渲染回答，单个换行也换行（`breaks`）。行为以它为准，插件目录的 `node_modules` 里有源码与说明：`dist/core/repair.d.ts`（未写完时怎么显示）、`safety.js`（哪些地址能打开）、`limits.js`（上限）、`cjk.js`（中文标点旁的加粗与网址）。不引入第三方库，用 Odin 自己实现下面列出的部分。

- [x] **B1 解析** — `ui/markdown.odin`，不依赖 `UI_Context`，可以单独测试
  - 块：`#` 与下划线式（`===`、`---`）标题 1–6 级；段落；无序（`-`、`*`、`+`）、有序（保留起始编号）与任务列表，可嵌套；引用，可嵌套、可含其他块；分隔线；`` ``` `` 与 `~~~` 围栏代码，取信息串第一个词作语言；缩进代码。
  - 行内：加粗、斜体、两者叠加、删除线、行内代码（含多个反引号）、反斜杠转义、常用实体（`&amp;`、`&lt;`、`&gt;`、`&quot;`、`&nbsp;`、数字实体）、`[文字](地址 "标题")`、`<https://…>`、正文里直接写的网址。图片按链接显示，文字用替代文本。
  - 中文：`**重要。**然后` 要能加粗；`https://example.com。后面` 的网址到 `com` 为止。`snake_case_name` 里的下划线不是斜体。
  - 本轮不支持的写法（表格放在 S5-C；公式、Mermaid、HTML 标签、引用式链接、脚注）原样显示文字。**任何输入都不能丢字**。
  - 恶意输入：嵌套最多 32 层，超出按文字显示；耗时与长度成正比，成千上万个不闭合的 `*`、`[`、`>` 不能卡住界面。不在 UTF-8 字符中间切开。
- [x] **B2 流式输出** — 会话 `run` 为 `busy` 且是最后一条的回答算"正在写"，只处理它最后一个块：
  - 没闭合的加粗、斜体、删除线、行内代码，按已闭合显示，不露出符号。
  - 没写完的先不显示，等后续内容：半个链接 `[文字](…`、只有标记的行（`- `、`> `、`## `）、还没有代码的围栏开头、写到一半的结束围栏、段落下面可能变成标题线的 `-`、`=`。
  - 没闭合的围栏一直显示为代码块。结束围栏到达、正文接着写时，已经显示的行不跳动。
  - 运行结束后按完整文本显示，不再隐藏任何内容。
- [x] **B3 排版缓存与可见范围** — `ui/markdown.odin`、`ui/board_chat.odin`、`proto/stream.odin`
  - 现状（读代码与探针）：每帧把所有条目的全文复制并重新折行。优化构建下 200 条各 3 KB 的回答每帧 3.7 ms，还不含真实字体与 GPU。
  - `Transcript_Entry` 增加内容版本号，`text` 或 `thinking` 变化时递增，由 Odin 自己维护，不进协议。
  - 每个条目缓存解析与折行结果，键是条目 id，按内容版本、宽度、DPI 失效。换会话、条目消失、`shell_destroy` 时释放。思考、工具输出与用户消息的折行也走缓存。
  - 流式追加时，前面没变的块直接复用，不重新折行。
  - 只为视口附近的内容建控件和绘制，其余只占高度。一条很长的回答或代码块内部也一样。
  - 每条消息仍有自己的控件和准确的位置：跳到某条消息（`pending_jump`）、滚动位置与 Quote 的行为不变。
  - 高度要在同一帧里算准：宽度在布局阶段才确定，折行必须用当前宽度，不能先用上一帧的宽度再跳一次。
  - 排版结果保留每行对应的文字范围与各段的横向位置。S5-D 的选区直接用它，不再改结构。
  - 静止帧的解析与折行次数为 0，静止后不请求帧。
- [x] **B4 样式** — 对照 `Transcript`、`DocMarkdown` 画板。画板的间距按 1 px = 1 dp，字号按 `Typography` 的对应关系（画板 14 px 是程序内 12 dp）
  - 正文 `12 dp`、行高 `20 dp`、`foreground` 色；段距 `8`，列表项距 `6`。
  - 标题：一级 `18`、二级 `16`、三级及以下 `13.5 dp`，字重 600，`text_color`，行高 1.3 倍，上距 `14`、下距 `6`；开头的标题没有上距。
  - 列表：编号与圆点用 `text_muted_color`，与文字相距 `8`，折行后与文字对齐；每级缩进 `18`。任务列表显示只读的勾选框，不能点。
  - 行内代码：等宽 `10.5 dp`，内边距 `1 × 5`，圆角 `4`，底色用 `overlay_tint_color`，与正文基线对齐。折行时每一段都有底色。
  - 引用：左侧 `2 dp` 竖线，内缩 `10`，文字用 `text_muted_color`。分隔线用 `hairline_color`，上下距 `10`。
  - 代码块：圆角 `6`，1 px 细线边框，底色与工具卡片相同；顶部一行高 `28`，左侧是语言（原样显示，没写就留空），右侧是复制按钮；代码等宽 `11 dp`、行高 `18 dp`，过长的行折行，制表符按 4 个空格宽。本轮不做语法着色。
  - 斜体是合成的：在字形图集里对位图按基线水平错切（斜率 0.2），双端共用一段代码，中文也生效。宽度与正体相同，不改测量回调的签名。
  - 用户消息、思考与工具输出仍是纯文本，样式不变。
- [x] **B5 代码块复制** — 复制的是代码原文，不含围栏，不受折行影响；写入剪贴板后用现有的 `common.copied` 提示。回答下方的 Copy 与 Quote 仍用原始 Markdown。
- [x] **B6 链接** — `Shell_Effects` 增加要打开的地址，`flush_shell_effects` 里调用 `host.open_external`。双端宿主已经实现，不改 C ABI
  - 只有 `http`、`https`、`mailto` 是链接，判断方法与 `safety.js` 相同：先去掉首尾空白与控制字符，再看协议名；非 ASCII 字符按百分号编码，已经编码的不重复编码。其他地址（`javascript:`、`file:`、`//host`、本地路径、`#片段`）只显示文字。
  - 用 `accent_color` 显示，悬停时加下划线并显示手形光标。一个链接折成多行时每一段都能点，悬停一起变化。
  - 在同一个链接上按下并松开才打开，按下后移开不打开。每次点击只打开一次。
  - 无障碍树里是可以按下的节点（用现有的 `Button` 角色），名称是链接文字。
- [x] **B7 截图** — 新增三个场景，中英文各一张：66 深色，标题、嵌套列表、引用、行内样式与分隔线；67 浅色，代码块、长链接与任务列表；68 正在写，未闭合的代码块在末尾。检查窄窗格（分屏）下没有溢出。
- [x] **B8 测试**
  - 解析：每种块与行内写法、中文标点、转义；不支持的写法原样保留文字；用固定种子生成的随机输入与逐字节截断，检查不越界、不切断字符、不丢字。
  - 流式：把一段含嵌套列表、长链接、未闭合代码块的文本逐字符追加，每一步都不露出半个标记，已完成的行的位置不变。
  - 缓存：用计数器断言静止帧为 0，追加时只重排变化的块；换会话、重连、`upsert_entry` 替换后内容正确且没有泄漏。
  - 链接与复制：每条规则各有用例，包括拖出后松开、折行的第二段、危险地址。

#### S5-C 贴底跟随、表格与 S5-B 修复

文件：`ui/markdown.odin`、`ui/board_chat.odin`、`ui/shell.odin`、`ui/core.odin`、`ui/layout.odin`、`ui/icons.odin`、`odin/tools/visual_review/main.odin`；新增 `odin/src/s5c_test.odin`

C1–C7 是 S5-B（`6dd3ec8`）的审查结果，先修这些，再做 C8–C10。

- [x] **C1 释放了临时内存（复现，可能崩溃）** — `ui/markdown.odin` 的 `emit_span`
  - 合并相邻同样式文字时，用默认分配器 `delete(prev.text)`，而 `md_parse_inlines_into` 解析链接文字时传进来的是临时分配器。`[a*b](https://a.b)`、`[x_1 * y](https://a.b)`、`[**a** *b](https://a.b)` 都会触发 bad free。
  - 分配与释放都用传入的分配器。文件里其他接收分配器参数的过程一并检查，包括 `[dynamic]` 数组。
- [x] **C2 增量缓存与完整解析结果不同（复现）** — `md_entry_cache_sync`
  - 现状：以空行结尾的块就算定稿。流式输出到 `- a` 加空行时列表被定稿，后面缩进的段落、代码块和下一个列表项都变成了单独的顶层块；运行结束后仍复用错误的前缀，不会改回来。`1. **第一步**\n\n   说明文字\n\n2. …` 这种最常见的写法就会显示错，`1. a\n\n1. b` 的编号也不对，缩进代码隔着空行会被切碎。
  - 列表、引用、缩进代码、表格能否继续，要看后面的内容。上游的规则是：块以空行结束，并且后面又有两个块时才定稿。
  - 要求：**每一步的缓存内容与高度都等于对同一段文本从头解析的结果**，运行结束后也一样。
- [x] **C3 上方内容变矮时，进入视口的消息缺内容（复现）** — `transcript_entry_near_viewport`
  - 是否建完整控件取决于上一帧的位置。上方的思考、工具输出收起后，下面的消息移进视口，这一帧只有占位，而且没有请求下一帧，会一直空着，直到用户再动一下。
  - 布局后若有占位的条目落在视口里，在同一帧补齐，不能画出缺内容的一帧。静止后仍不请求帧。C8 的跟随底部与跳转也依赖这一点。
- [x] **C4 特殊符号多的长文本耗时按平方增长（复现）**
  - 约 48 KB 的 `&`、`[`、`<`、`![`、`*a … b*`、`~~a … b~~` 单次解析 70–200 ms，长度变 4 倍时耗时变 15–28 倍。
  - 原因：`md_push_inline_text_tok` 与 `emit_span` 每次追加都重新拼接整个字符串，样式标记又逐个扫过两个分隔符之间的所有片段。改成线性。
- [x] **C5 解析结果与上游对齐（复现）** — 对照用例在 [`plugin/test/fixtures/markdown.cases.json`](../plugin/test/fixtures/markdown.cases.json)，由上游解析器生成，格式见 [`odin/tools/markdown_cases/gen.mjs`](../odin/tools/markdown_cases/gen.mjs) 开头的注释。`cases` 是完整文本的结果，`streams` 是正在写时每输入一个字符后的结果，只在显示变化时记录。两组都要逐条一致（比较前去掉首尾空白）。目前 `cases` 有 21 条不一致，另有 137 条是还没做的表格；`streams` 有 31 段不一致。主要原因：
  - 段落里有一个不配对的 `[`，后面的链接全部失效：`区间 [0, 1) 见 [链接](https://e.com)`。
  - 紧跟在文字后面的网址不是链接：`见https://example.com/a，`。中文里很常见。
  - 列表项或引用里最后是代码块、标题时，下一行没有缩进的文字被并进去；里面没闭合的围栏会吞掉后面所有不带标记的行；引用外的 `===` 把引用里的段落变成标题。续行只适用于仍然打开的段落。
  - 正在写时：`~~~` 代码块里有奇数个反引号，结束围栏后又被补上反引号，围栏露出来；分隔线下面刚打出一个 `_` 或 `*`，分隔线消失；`https://` 后面还没有内容时先不显示。
  - 正文里的邮箱地址是 `mailto:` 链接；`__重要。__然后` 与 `_（b）_C` 要能加粗、斜体，规则与 `*` 相同（只对中文标点）。
  - 不要用 `plugin/node_modules` 里的解析器自己核对：它搭配的 `marked-cjk-friendly` 0.1.4 返回格式变了，连 `**bold**` 都解析不出来。需要更多用例时，改 `sources.json` 后用上面的脚本生成。
- [x] **C6 样式变化处断行不对（复现）** — `md_lb_layout_inlines`
  - 每个样式片段单独折行，行首会出现标点（`**重点**，` 的逗号），英文单词中途变样式时被拆成两行（`**bold**ly`）。纯文本以前没有这个问题。
  - 断行位置按整段文字决定，与样式无关：句读和右括号不到行首，左括号不留在行尾，单词不从中间断开（单词本身比一行还宽时除外）。
- [x] **C7 无障碍名称（读代码发现）** — 回答正文的无障碍名称是原始 Markdown，读屏会念出星号与网址。改成显示出来的纯文字。
- [x] **C8 停在底部** — `ui/shell.odin`、`ui/layout.odin`、`ui/board_chat.odin`
  - 现状（读代码）：滚动位置只是一个像素值。新内容到达时停在原处，要手动往下滚；换会话后沿用上一个会话的位置。
  - 行为以上游 `vendor/pi/apps/roam/plugins/transcript/list/plain-list.tsx` 与 `glide.ts` 为准。只有两种状态：**跟随底部**与**停在读者的位置**。
  - 跟随底部时，内容或视口高度变化（追加、新条目、排队消息、请求卡片、Composer 变高、窗口缩放）在同一帧里回到底部，没有缓动，也没有一帧落在旧位置。
  - 只有读者向上移动才离开底部：滚轮、触控板或拖动滚动条，移动 1 px 也算。向下滚但没到正在增长的底部，仍然跟随。
  - 读者自己滚到距底部 `4 dp` 以内，恢复跟随。鼠标按着滚动条时不改写位置。
  - 停在读者的位置时，视口里第一条可见消息的位置不变：上方内容变高变矮、窗口变宽变窄都不移动它。那条消息消失时保持最近的位置。
  - 打开会话从底部开始；重连、重新订阅后保持原来的位置与状态。`pending_jump` 跳到的位置算读者的位置，已在底部则跟随。
- [x] **C9 滚动到底部** — `ui/board_chat.odin`、`ui/icons.odin`
  - 不在底部时，在消息区底部居中显示圆形图标按钮（直径 `28 dp`，距消息区底部 `8`，新增向下箭头图标，悬停、按下与焦点样式同其他图标按钮），无障碍名称用现有的 `transcript.scroll_to_bottom`。不遮挡 Composer 与排队消息的按钮，按下时不触发下面的链接。
  - 按下后约 300 ms 减速滑到底部；距离超过一屏时先跳到只差一屏的位置。途中底部继续增长就追到新的底部；读者滚动或按下鼠标会停在当前位置。到达后恢复跟随。
  - 关闭动画或正在缩放窗口时直接到底。出现与消失可以淡入淡出，结束后不请求帧。
- [x] **C10 表格** — `ui/markdown.odin`
  - 解析按 C5 的对照用例：表头与分隔行的列数相同才是表格，正文每行缺的留空、多的忽略；`\|` 是竖线字符，没有转义的 `|` 即使在行内代码或加粗里也分列；遇到空行或另一种块结束，普通文字行仍算一行。可以在列表与引用里，单元格里可以有行内样式与链接。
  - 上限 64 列、20,000 个单元格，超出的部分按文字显示。
  - 正在写时：行首是 `|` 的表头，在分隔行写完整并换行之前先不显示；之后每行写完整一行才显示。
  - 样式对照 `DocMarkdown` 画板：文字 `11 dp`、行高 `18 dp`，表头 `text_muted_color`、字重 400，正文 `foreground`，每行下方 `1 px` `hairline_color`，单元格内边距上下 `5`、右 `8`、左 `0`。对齐按分隔行，没写就靠左。
  - 列宽按内容：首列不超过 24 个字符、其他列不超过 16 个字符宽时不折行，更宽的列至少这么宽，再按剩余宽度分配并折行（中文算两个字符宽）。总宽小于正文宽度时，表格铺满正文宽度。
  - 仍放不下时，表格自己横向滚动，不撑宽消息，下方显示可以拖动的细滚动条。横向滚动不影响竖直滚动，也不算读者离开底部。横向位置在流式输出、重新排版后保留。滚出范围的单元格不绘制，里面的链接不能点。
- [x] **C11 截图** — 新增三个场景，中英文各一张：69 深色，不在底部，显示滚动按钮，对话里有列表套代码块；70 浅色，正文宽度内的表格（对齐、行内代码、链接、折行）；71 深色，分屏窄窗格里横向滚动的宽表格。
- [x] **C12 测试**
  - C5 的对照用例全部跑一遍（`#load`）；用同一批文本按 1 个字符与随机长度两种步长喂给缓存，每一步与从头解析比较内容和高度（C2）。
  - C1、C3、C4、C6 各有回归用例；C4 用计数或 4 倍长度的耗时比判断，不写死毫秒数。
  - 跟随底部：C8 的每条规则各一个用例，断言同一帧的位置；C9 的滑动、中断与静止后不请求帧。
  - 表格：列宽、折行、对齐、横向滚动与裁剪、滚动后的链接位置。

#### S5-D 选区、复制与 S5-C 修复

文件：新增 `ui/selection.odin` 与 `odin/src/s5d_test.odin`；`ui/shell.odin`、`ui/core.odin`、`ui/layout.odin`、`ui/markdown.odin`、`ui/board_chat.odin`、`ui/board_review.odin`、`ui/menu.odin`、`hosts/windows/OdinLayer.cs`、`hosts/windows/OdinControlPlane.cs`、`hosts/windows/PiRemastered.Tests`、`odin/tools/markdown_cases/sources.json`、`odin/tools/visual_review/main.odin`、`README.md`、`docs/architecture.md`

D1–D5 是 S5-C（`d8f7b6d`）的审查结果，先修这些，再做 D6–D12。

- [x] **D1 上方内容变矮时，读者看的消息跳走（复现）** — `ui/shell.odin` 的 `shell_sync_transcript_scroll`
  - 读者停在距底部 84 dp 处，上方 40 行思考收起后，第一条可见消息从视口顶端 2 dp 跳到 566 dp。
  - 原因：布局先把滚动位置夹到变小的范围里，之后又加上一次高度差，修正了两遍。
  - 按“锚点在新内容里的位置减去它原来的视口偏移”直接算出新位置，再夹到有效范围。没走完的滚轮缓动保留剩余的距离。
- [x] **D2 离开对话再回来，位置丢失（复现）** — `ui/shell.odin`、`ui/board_chat.odin`
  - 停在读者的位置时，切到 Files 标签再回来，或者去 Inbox 再回到同一个会话，对话都停在最顶端。
  - 对话的控件重建后（切换标签、换页面、分屏、放大窗格、关闭设置），同一个会话恢复原来的状态与位置，第一帧就在正确的位置。只有换了会话才从底部开始。
- [x] **D3 浮层下面的内容响应滚轮（复现）** — `ui/core.odin`、`ui/layout.odin`、`ui/shell.odin`、`ui/markdown.odin`
  - 命令面板打开时在上面滚滚轮，下面的对话跟着滚，并且离开了底部。
  - 原因：滚轮分发（`ui_signal_from_box`）、竖直滚动条（`handle_scrollbar_drag`）、`shell_handle_pointer` 开头的贴底处理、表格的横向滚轮与滚动条都只判断几何位置，不看上面有没有浮层。
  - 鼠标位置被面板、菜单、下拉、设置、账户或确认框盖住时，下面的滚动容器、滚动条、表格与链接都不响应。浮层自己的列表照常滚动。规则写在一处，各处共用。
- [x] **D4 最后一格滚轮直接跳到底部（复现）** — `ui/shell.odin`
  - 向下滚到距底部 4 dp 以内时，剩下的距离（最多 56 dp）在一帧里跳完。
  - 缓动走完再恢复跟随。途中底部继续增长就追到新的底部。
- [x] **D5 引用里的表格吞掉后面的正文（复现）** — `ui/markdown.odin`
  - `> | a | b |\n> | --- | --- |\n> 1 | 2\n后面` 里，“后面”应当是引用外的段落，现在变成了表格的一行。引用里，没有 `>` 的续行只适用于仍然打开的段落。
  - 列表不同：上游的列表项会继续收下没有缩进的普通行，所以列表里的表格仍把它当作一行。现在的结果已经一致，不要改。
  - 把这个例子和列表里的写法（`- | a | b |\n  | --- | --- |\n  1 | 2\n后面`）加进 `sources.json`，用 `gen.mjs` 重新生成对照用例，再在 `plugin/` 里跑 `npm run format`。生成结果不手改。
- [x] **D6 选区模型** — `ui/selection.odin`
  - 整个窗口同时只有一个选区，属于一个区域：对话、文件内容或 Diff。起点与终点记成内容位置（对话是条目 id、部分、块、字节偏移；文件与 Diff 是源文本的行与字节偏移），不记像素。滚动、折行、窗口缩放后仍指向同样的文字。
  - `Md_Cached_Block.plain_text` 现在丢掉了自动折行处的空格，会随宽度变化。改成与宽度无关的完整文字，折行只体现在各行的范围里。
  - 对话里能选：用户消息、回答、思考、工具的参数与输出，可以跨消息。文件与 Diff 只选代码文字。时间、按钮、卡片标题、行号、`+`/`−`、hunk 标题不能选，拖过时跳过。中间收起的部分不算在内。
  - 流式追加不影响已有选区。选中的文字本身变化、条目消失、收起起点或终点所在的部分、换会话、换文件、Diff 更新时清除选区。
- [x] **D7 鼠标**
  - 在文字上按下并移动超过 3 dp 开始拖选。没有移动就松开，或者在选区外按下左键（包括点进输入框），清除选区。按下在按钮、折叠标题、滚动条上不开始拖选。
  - 按下在链接上再拖动是选文字，松开时不打开链接。
  - 双击选词，继续拖动按词扩展：连续的字母、数字、下划线是一个词；连续的中日韩文字算一段，到标点或空白为止；标点单独一个。三击选中一个段落或一行代码（macOS 的点击次数会超过 3，都按三击处理）。`Shift` + 点击把终点移到那里。
  - 拖到区域上下边缘外时自动滚动，离得越远越快，按住不动也继续，松开停止。拖选期间对话不跟随底部，松开后按 C8 判断是否还在底部。
  - 文字上方显示文本光标，链接上仍是手形。被浮层盖住时按 D3 处理。
- [x] **D8 复制** — `Ctrl+C` / `⌘C`
  - 复制显示出来的文字：自动折行不产生换行，也不少空格；段落之间空一行；列表项各占一行，从头选中的项带上 `- ` 或编号；表格的单元格用制表符分隔；代码与原文逐字相同，制表符不变成空格；两条消息之间空一行。屏幕外的部分也要完整。
  - 输入框里新建选区会清除内容选区，反过来也一样，所以 `Ctrl+C` 只有一个目标。复制后选区保留，用现有的 `common.copied` 提示。
  - 顺带修一个问题（读代码发现）：输入框与命令面板没有选中文字时，`Ctrl+C` 会复制全部内容，覆盖用户的剪贴板。改成没有选区时不动剪贴板。
- [x] **D9 右键与引用**
  - 有选区时，在该区域里点右键，现有菜单的最上面多出 `复制` 与 `引用回复`（后者只在对话里），下面接一条分隔线，标注真实的快捷键，图标与顺序对照 `ContextMenu` 画板。右键不清除选区。
  - `⌥⌘Q` / `Ctrl+Alt+Q` 把对话选区作为引用插进 Composer，与回答下方的 Quote 用同一段代码。选中的代码放进围栏。修饰键必须完全相符。
  - macOS 上没有处理的 `⌥⌘Q` 会落到系统菜单的“退出并保留窗口”。在会话页里，没有选区时也吃掉这个按键，但不做任何事；其他页面不拦截。
  - Windows 上没有对话选区时不拦截 `Ctrl+Alt+Q`。
- [x] **D10 Windows 的 `AltGr`** — `hosts/windows/OdinLayer.cs`、`OdinControlPlane.cs`
  - 现状（读代码）：`AltGr` 被当成 `Ctrl+Alt` 传给 Odin。波兰语布局打 `ń` 会新建会话，打 `ć` 会复制；德语布局打 `@` 就是 `Ctrl+Alt+Q`，会触发新加的引用。
  - `Ctrl` 与 `Alt` 同时按下，并且当前键盘布局里这个组合键会打出可见字符时，传给 Odin 的修饰键去掉 `Ctrl` 与 `Alt`。用 `ToUnicodeEx` 判断，传入不改变键盘状态的标志（`0x4`），按下与松开用同一规则。
  - 判断结果到修饰键的换算写成纯函数，在 `PiRemastered.Tests` 里测试。不改 C ABI。
- [x] **D11 绘制** — 底色用 `accent_color`，深色主题 30%、浅色主题 22% 不透明度，画在文字下面，代码块、行内代码与 Diff 增删底色上面，文字颜色不变。连续的行之间没有缝隙；空行选中时显示一小段底色。只为可见的行计算。静止后不请求帧。
- [x] **D12 截图与测试**
  - 截图中英文各一张：72 深色，跨越段落、列表与代码块的选区，带有 `复制`、`引用回复` 的右键菜单；73 浅色，分屏，右侧 Diff 里有跨越增删行的多行选区。
  - D1–D4 各有回归用例，断言同一帧里的位置。D3 覆盖面板、菜单、下拉，以及浮层自己的列表仍能滚动。
  - 选区的每条规则各有用例：跨消息、折行、缩放后仍是同样的文字、流式追加、边缘滚动、链接上拖动、双击中文与英文、三击、`Shift` + 点击、制表符、屏幕外内容、每个清除条件、剪贴板不被空选区覆盖、快捷键在 macOS 与 Windows 下的键码、静止后不请求帧。
  - 复制的对照用例：同一段内容在两种宽度下全选，复制结果逐字相同。

#### S5-E 收尾

文件：`ui/selection.odin`、`ui/core.odin`、`ui/markdown.odin`、`ui/shell.odin`、`odin/src/s5d_test.odin`；新增 `odin/src/s5e_test.odin`

E1–E6 是 S5-D（`43fd6f2`）的审查结果。本轮不加新功能。

- [x] **E1 消息多时每帧耗时按平方增长（复现）** — `ui_point_occluded`、`sel_hit_test_region`、`shell_finalize_markdown_interactive`
  - 同样的内容，200 条消息从每帧 0.20 ms 变成 0.55 ms，800 条从 0.60 ms 变成 7.0 ms。鼠标停在对话上时每帧都这样。
  - 原因：每个可选区域都调用一次遮挡判断，每次又遍历全部控件。
  - 同一帧、同一位置、同一层的遮挡结果只算一次；先用位置排除，再做其他判断。800 条消息时，每帧耗时回到 S5-C 的水平（误差 20% 以内）。
- [x] **E2 边缘滚动的速度受鼠标事件影响（复现）** — `shell_update_selection`
  - 拖到边缘外 1 秒：鼠标不动滚 262 dp，每帧 1 个移动事件滚 498 dp，每帧 8 个滚 1237 dp。高回报率鼠标会滚得太快。
  - 只按经过的时间滚动，与收到多少个事件无关。
- [x] **E3 看不见的选区还能复制（复现）** — `shell_validate_selection`
  - 选中对话文字后切到 Files 标签或 Inbox，选区仍然有效，`⌘C` 会用看不见的文字覆盖剪贴板。
  - 选区所在的区域不再显示时（切换标签、换页面、关闭窗格）清除选区。设置、面板、菜单盖在上面时不清除。
- [x] **E4 浮层打开时 `⌥⌘Q` 会退出应用（复现）** — `shell_handle_key`
  - macOS 会话页里打开命令面板、菜单或下拉时，这个按键没有被处理，会落到系统菜单的“退出并保留窗口”。
  - 会话页里总是吃掉这个按键，浮层打开时不做任何事。
- [x] **E5 选词会停止跟随底部（复现）** — `shell_update_selection`、`shell_sync_transcript_scroll`
  - 停在底部时双击选词，按住的瞬间来了新消息，松开后就不再跟随。
  - 拖选本身不算离开底部。按下时在跟随底部，并且拖选期间没有滚动过，松开后继续跟随。期间滚动过的，仍按 C8 判断。
- [x] **E6 复制列表丢失层级（复现）** — `ui/selection.odin`、`ui/markdown.odin`
  - `- a\n  - b\n    1. c` 复制出来是并排的三行。引用回复时，嵌套结构也丢了。
  - 嵌套的列表项按上一级标记的宽度缩进（`- ` 是 2 个空格，`1. ` 是 3 个），以选区里最外层的列表项为起点。任务项带上 `- [x] ` 或 `- [ ] `。
  - 引用时，列表项里的后续段落与代码围栏也同样缩进，仍属于那个列表项。复制时代码与原文逐字相同，不加缩进。
- [x] **E7 测试**
  - E2–E6 各有回归用例。E1 用遮挡判断遍历控件的次数断言，不用计时。
  - S5 的完成标准写成一个用例：逐字输出一段含未闭合代码块、嵌套列表、表格与长链接的回复，除最后一个块以外，前面的块位置与文字都不变；运行结束时高度不变，之后不再请求帧。

**完成标准**（S5 整体）：流式输出一段含未闭合代码块、嵌套列表与长链接的回复，布局不跳动；120 Hz 下帧耗时不超过 8.3 ms；输出结束后不再请求帧。

### S6 输入体验

文件：`odin/src/ime/composition.odin`、`widgets.odin`、`board_chat.odin`

- [x] 硬换行与自动折行，高度在 `24–180 dp` 间变化（单行 24 按 `Composer` 画板，取代原来写的 32），超出后内部滚动。Inbox 的答复框一起改成多行，届时去掉 S4-B V7 对它的换行处理。
- [x] 鼠标定位与拖选、上下方向键、剪切、撤销与重做。
- [x] IME 候选框跟随当前行。
- [x] 换输入框时让系统输入法也结束组字。S4 收尾的 X4 只清掉了 Odin 这一侧，宿主不知道：macOS 的 `markedText` 与候选框还在，继续打字会把整段拼音带进新的输入框（读代码发现，待真机确认）。在 C ABI 加一个由 Odin 通知宿主取消组字的回调，双端一起改（用户 2026-12-25 同意）。
- [x] Composer 悬浮 Dock 与渐隐（G3）。
- [x] `@` 引用文件。原计划用已加载的 `files.tree`，但它只有一层目录；上游公开契约里有整个工作区的搜索（`Files.search`），改用它。
- [x] 底栏右侧的上下文用量与费用，对照 `Composer` 画板与 `design-system.md` 的窄宽规则。先给协议加一个只含这几个数字的轻量字段，不能让 `session.info` 常驻订阅（见 S4-A 的 A2）。

**完成标准**：中文 IME 在第 1 行、折行处与第 5 行输入，候选框位置正确，**macOS 与 Windows 真机各验一次**；粘贴 200 行文本不丢字符，可一次撤销。

S6 分四轮：S6-A 多行编辑与输入法，S6-B 按键对齐上游、Dock 与用量，S6-C `@` 引用文件，S6-D 收尾。后三轮的小节在前一轮审查后写。

#### S6-A 多行编辑与输入法

文件：`odin/abi/pi_odin.h`、`odin/src/abi.odin`、`engine.odin`、`ime/composition.odin`、`ui/widgets.odin`、`ui/board_chat.odin`、`ui/request_card.odin`、`ui/shell.odin`；`hosts/macos/Sources/`（`CPiOdin/shim.c`、`PiRemasteredKit/OdinBridge.swift`、`OdinTextInput.swift`、`OdinSurfaceView.swift`）；`hosts/windows/`（`OdinNative.cs`、`OdinBridge.cs`、`OdinLayer.cs`、`OdinFocusHost.cs`）；`docs/i18n-tokens.json`、`odin/tools/visual_review/main.odin`；新增 `odin/src/s6a_test.odin`

本轮不改发送、排队与停止的按键（S6-B 再做），不改 Dock 与底栏，不改协议与插件。命令面板与菜单搜索框保持单行。

- [x] **A1 编辑操作** — `ime/composition.odin` 的 `Text_Buffer`，不依赖界面，可以单独测试
  - 增加按词左右移动、删除到词首或词尾、删除到行首、剪切、撤销与重做，以及内容版本号（`data` 变化时递增）。
  - 词的边界复用 `sel_word_bounds_in_text` 的规则，挪到两边都能用的地方，不写第二份。
  - 撤销记录：每条保存位置、删掉的文字、插入的文字、操作前后的光标与选区。
    - 连续打字合并成一条；词与词之间断开（空白之后再输入非空白时开始新的一条），移动光标、换行、粘贴、输入法上屏、改为删除时也断开。连续按 Backspace 同样合并。
    - 粘贴、输入法上屏、剪切、引用回复各是一条，一次撤销。
    - 撤销后再编辑，重做记录清空。记录总量不超过 4 MiB，超出时丢掉最早的。
  - 任何改 `data` 的地方都要经过这些过程，否则撤销会按错误的位置改文字。换会话时记录跟着草稿走，切回来还能撤销；两份草稿合并时清空。发送后清空，撤销不能把已经发出的文字拿回来。
- [x] **A2 折行** — `ui/widgets.odin`
  - 一份折行结果同时用于高度、绘制、点击定位、上下移动与输入法位置，不各算一遍。用现有的 `ui_wrap_para_spans` 分行；它会去掉行末空格，编辑时这些字节要归到该行末尾，光标能停在里面，画在可见宽度之内。结尾的换行后面要有一个空行。
  - 折行点两侧是同一个字节位置时（中文没有空格，很常见），光标要记住自己在上一行末尾还是下一行开头。在折行处按 End、点击行尾右侧，光标停在当前行末尾，不跳到下一行。
  - 组字中的文字参与折行，超过一行时也折行，下划线分段画。
  - 缓存按内容版本、组字内容、宽度、字号与 DPI 失效。静止帧的折行次数为 0；只画可见的行。
- [x] **A3 Composer 与答复框** — `build_composer_widget`、`request_card.odin`
  - 正文 12 dp、行高 20 dp（画板 14 px、行高 1.65，按既有对应关系）。文字区上下各留 2，单行高 24，最高 180。窗格很矮时不超过窗格高度的 40%，但至少 64。
  - 卡片内边距按画板为上 10、右 8、下 8、左 12，文字区与按钮行相距 6。Start 页用同一个控件。
  - 高度在同一帧里算准（用现有的 `measure_height`），不能先按旧高度画一帧。对话停在底部时，输入框变高后仍停在底部；用户在上面阅读时，正在看的内容不动。
  - 内容超过高度时内部滚动，滚轮与现有滚动条都可用。只有光标移动或文字变化时才滚到光标处，滚轮滚开后不能每帧拉回来。
  - 答复框：最少 2 行，内边距上下 8、左右 10，其余与 Composer 相同，最高 180。锁定、提交中、超长提示的行为不变。
  - 草稿里的 `scroll_x` 换成纵向滚动位置。
- [x] **A4 按键** — `handle_text_buffer_edit_key`，Composer 与答复框共用

  | 动作 | macOS | Windows |
  | :--- | :--- | :--- |
  | 上下移动一行（按折行后的行） | `↑` `↓` | `↑` `↓` |
  | 行首、行尾 | `⌘←` `⌘→`、`Home` `End`、`⌃A` `⌃E` | `Home` `End` |
  | 文首、文尾 | `⌘↑` `⌘↓` | `Ctrl+Home` `Ctrl+End` |
  | 按词移动 | `⌥←` `⌥→` | `Ctrl+←` `Ctrl+→` |
  | 按词删除 | `⌥⌫` `⌥⌦` | `Ctrl+Backspace` `Ctrl+Delete` |
  | 删除到行首 | `⌘⌫` | — |
  | 剪切 | `⌘X` | `Ctrl+X` |
  | 撤销、重做 | `⌘Z` `⇧⌘Z` | `Ctrl+Z` `Ctrl+Y` `Ctrl+Shift+Z` |

  - 移动类按键加 `Shift` 扩展选区。连续上下移动时记住最初的横向位置；在第一行按 `↑` 到文首，在最后一行按 `↓` 到文尾。有选区时按 `←` `→` 收到选区的那一端。按词向右时，macOS 停在词尾，Windows 停在下一个词的开头。
  - `⌃A` 在 macOS 上现在是全选，改为行首；全选只用 `⌘A`。没有选区时剪切不动剪贴板。
  - 修饰键要完全匹配。Windows 的 `Ctrl+Alt+…` 可能是 `AltGr` 输入的字符，不能当成编辑键。
  - Composer 里 `Enter` 发送、`Shift+Enter` 换行，不变。答复框按上游的多行表单改为 `Enter` 换行，`⌘Enter`、`Ctrl+Enter` 提交，因为提交后不能撤回；小键盘的 Enter 相同。
  - 组字时这些键都归输入法，不改文字，也不撤销。
  - 命令面板的输入框也接上剪切、撤销、按词移动与删除；上下键在那里仍然选择条目。
- [x] **A5 鼠标**
  - 点击定位到最近的字符，`Shift+点击` 扩展选区，按住拖动选择，双击选词，三击选一段（硬换行之间）。双击或三击后继续拖动，按词或按段扩展。
  - 拖到文字区上下边缘以外时滚动，速度只与时间有关（同 E2），只在拖动期间请求帧。
  - 输入框里出现选区时清除对话与文件里的选区，反过来也一样，沿用 S5-D 的规则。选区颜色用 `selection_background`，选中的硬换行在行末多画一小段。
- [x] **A6 取消组字的回调** — C ABI、双端宿主、`shell_sync_ime_target`
  - 现状（读代码）：换输入框时 Odin 清掉自己的组字状态，宿主仍在组字，后面的按键继续交给输入法，整段拼音会进入新的输入框。
  - `pi_odin_host` 末尾追加 `void (*ime_cancel)(void *user_data, pi_odin_view *view)`。含义：Odin 已经丢弃当前组字，宿主要让系统输入法结束，不提交任何文字。`PI_ODIN_ABI_VERSION` 不变。
  - `pi_odin_engine_create` 现在拒绝比自己小的结构，与头文件"字段可以追加"的约定不符。改为接受没有这个字段的旧宿主，只复制它声明的长度，缺的回调当作空。
  - Odin：凡是主动丢弃组字的地方（换输入框、换会话、打开设置或面板、焦点消失）都走同一个过程，清状态并记下要通知宿主。宿主自己结束的（上屏、清空组字）不通知。没有输入框接收文字时收到组字，也通知宿主取消。
  - 在正在组字的输入框里按下鼠标：先把组字中的文字原样留在原处（与系统输入框相同，可以撤销），再通知宿主，然后移动光标。
  - macOS：立刻清空 `markedText`，再调用 `inputContext?.discardMarkedText()`。Windows：用现有的 `OdinImeBridge.CancelComposition`。
  - 取消过程中系统会同步回调（macOS 的 `unmarkText`、`insertText`，Windows 的 `WM_IME_COMPOSITION`、`WM_IME_ENDCOMPOSITION`），这些一律忽略，不能把旧拼音送进新输入框，也不能重新进入 Odin。取消发生在输入法自己的回调里时，等回调返回后再调用系统接口。
- [x] **A7 输入法位置与单位**
  - `ime_caret` 上报光标所在行的位置。组字文字跨行时，用光标所在的那一行，横坐标取该行里组字文字的起点。光标滚出可见区时，收到文字区边缘。
  - macOS 的 `setMarkedText` 把 UTF-16 位置直接传给 Odin，而 Odin 按字符数理解，组字里有 emoji 或扩展汉字时光标会错位（读代码发现）。在 Swift 里换算成 Unicode 标量个数，与 Windows 一致。
  - Windows 的 `OnCharacterReceived` 一次收到半个代理对，直接转成 UTF-8，从表情面板输入的 emoji 变成两个 `U+FFFD`（读代码发现）。先存下高位，等低位到了再一起发送；没有配对的半个丢弃。
- [x] **A8 粘贴与输入**
  - 多行输入框把 `\r\n` 和单独的 `\r` 换成 `\n`，去掉除 `\n`、`\t` 以外的控制字符。制表符保留，显示为 4 个空格宽。答复框不再用 `sanitize_single_line_text`；命令面板与菜单搜索仍用。
  - 剪贴板超过 1 MiB 时现在什么都不发生。改为提示没有粘贴，新增文字键 `composer.paste_too_large`（`The clipboard text is too long to paste.`／`剪贴板内容太长，没有粘贴。`）。
- [x] **A9 截图** — 中英文各一张：74 深色，Composer 五行，中英混排，有折行与选区；75 浅色分屏，内容超过 180 dp，滚到中间；76 答复框四行；77 折行处正在组字，下划线跨两行。已有截图里 Composer 的位置会变，逐张确认只有这一处变化。
- [x] **A10 测试**
  - 编辑：撤销与重做的每条合并规则；用固定种子随机编辑 2000 步后全部撤销，等于最初内容，再全部重做，等于最终内容；不切断 UTF-8 字符。
  - 折行：中文、长英文单词、行末空格、结尾换行、空文本、制表符；点击每一行的开头、中间与末尾，得到的位置再算回坐标要落在同一行。折行处的 End、上下移动的横向位置。
  - 高度：1 行、5 行、200 行时的高度；增高后对话仍在底部；滚轮滚开后静止不拉回；静止帧的折行次数为 0，不请求帧。
  - 粘贴 200 行（含 `\r\n`）不丢字符，一次撤销回到粘贴前。换会话再换回来能继续撤销。
  - 输入法：第 1 行、折行处、第 5 行的位置；换输入框时回调正好一次，上屏与清空组字时不回调；在组字中点击，文字留下且回调一次；取消后再来的上屏不进新输入框。旧宿主（`struct_size` 少一个指针）能创建引擎，不调用空回调。
  - 宿主：`ABIContractTests` 与 `PiRemastered.Tests` 更新结构大小与字段顺序；macOS 测试取消时不提交、不重入，以及 UTF-16 换算；Windows 测试代理对的拼接（写成不依赖窗口的函数）。

#### S6-B 按键对齐、Dock 与用量

文件：`plugin/protocol.ts`、`plugin/stream.ts`、`plugin/test/`；`odin/src/proto/stream.odin`、`subscriptions.odin`、`engine.odin`、`ime/composition.odin`、`ui/widgets.odin`、`ui/selection.odin`、`ui/board_chat.odin`、`ui/shell.odin`、`ui/menu.odin`、`ui/icons.odin`、`ui/theme.odin`；`hosts/windows/`（只有 B3）；`docs/i18n-tokens.json`、`odin/tools/visual_review/main.odin`；新增 `odin/src/s6b_test.odin`

协议字段见 [`protocol.md`](protocol.md) §2.6。画板看 `Composer`、`ChatDock`、`Main`、`WinMain`，度量看 `design-system.md` §7.3。不改 C ABI 与控制面消息。

S6-A 审查：随机操作 1.5 万步，光标、折行、高度与滚动都没有出错；10 万字节的文本里每次按键约 2 ms（`-o:speed`），只折行一次；各种窗口宽度下静止帧不折行。下面 B1–B5 是要修的，先做完再做新功能。

- [x] **B1 选中文字后组字，旧文字不消失**（复现）
  - 选中 `hello world` 里的 `world` 输入拼音 `shijie`，显示成 `hello worldshijie`，拼音与候选框排在旧文字后面，上屏后才变成 `hello 世界`。
  - 原因是 `ime.build_display_text` 只在光标处插入组字文字。改为组字期间不显示被选中的部分，组字从选区起点开始。
  - 文本本身仍在上屏时才改，和现在一样算一步撤销；取消组字后原文与选区还在。命令面板用同一个过程，一起修好。
- [x] **B2 双击选词偏半个字**（复现）
  - 双击一个词最后一个字的右半边，选到的是后面的空格或标点；中文每个字宽 12 dp，很容易碰到。对话、文件与 Diff 的双击也有同样的问题（S5-D 起）。
  - 原因是命中位置取的是最近的字符边界，再用边界后面的字选词。双击应以鼠标所在的那个字为准，拖动扩展按词选时也一样。单击定位仍取最近的边界。
  - 在自动折行的行尾右侧双击，选这一行的最后一个词，不选下一行的第一个词。
- [x] **B3 Windows 取消组字晚一步**（读代码发现）— `OnImeCancelNative` 用 `Dispatcher.TryEnqueue` 异步取消，排队期间到来的上屏或组字消息会进入新输入框。在回调里立刻记下"正在取消"，直到取消执行完，这期间的组字与上屏都丢弃。判断写成不依赖窗口的函数并测试。
- [x] **B4 macOS 的 `⌘⌫`** — 光标已在行首时现在没有反应。系统输入框会删掉前一个字符（通常是换行），连续按可以一行行往上删，照此处理。
- [x] **B5 输入框的右键菜单** — S6-A 之后可以用鼠标选字，右键却只有新建会话等全局项目。在 Composer 与答复框里右键时，菜单最上面加 `剪切`、`复制`、`粘贴`，下接分隔线。没有选区时前两项禁用；右键不改变选区。执行后焦点回到输入框，走与快捷键相同的过程。
- [x] **B6 发送与停止的按键** — 对照上游 `plugins/transcript/composer-keys.ts`
  - `⌥Enter`、`Alt+Enter`：把消息排在当前运行之后（`mode: "follow-up"`），不管按钮上选的是哪种方式，也不改变那个选择。Start 页与 `Enter` 相同。小键盘的 Enter 相同，组字时不处理。
  - `Esc` 只在 Composer 可见、没有内容（含组字）时停止运行。写了内容时按 `Esc` 不停止，也不清空，避免误停。关闭菜单、弹层与离开答复框的行为不变。
  - Stop 按钮按画板在文字后加次级色的 `Esc`，只在此时按 `Esc` 真的会停止时显示。发送方式菜单里 `follow-up` 一行标注 `⌥Enter`／`Alt+Enter`。
  - `⌘Enter`、`Ctrl+Enter` 在 Composer 里仍不处理。上游只在多人会话里用它切换发给谁，而我们不知道会话里有没有别人（见 S3-0）。
- [x] **B7 插件**
  - 按 §2.6 实现 `usage`、`billing` 与 `session.dock`。`usage` 的缓存按已提交条目与账目判断是否变化，流式输出的每个词元不重算。
  - 持有的引用在 `finally` 或 teardown 里释放；1.5 秒的定时器随订阅结束清除。
  - 测试：`stream.test.ts` 覆盖每个字段的有无、流式期间不发 `set_usage`、`billing` 晚到、分组规则、1.5 秒规则、读不到时省略。`live.test.ts` 对真实 Pi 跑一次 `session.dock` 与 `usage`。两端共用 `transcript.entries.usage.json`、`session.dock.json`。
- [x] **B8 底栏右侧的数字** — `##composer_footer`，只在已有会话里显示
  - 从左到右：上下文按钮（14 dp 圆环加 `124K/1M`，高 22、左右内边距 6、圆角 4）、缓存命中率 `CH 97%`、费用 `$0.42 (sub)`。字号与左侧模型名相同，次级色，`(sub)` 再淡一级；按订阅计费时才有 `(sub)`。
  - 宽度按 Composer 算：大于 560 全部显示；不大于 560 去掉命中率；不大于 430 只留上下文。这一组不压缩，放不下时左侧的模型名省略。
  - 圆环是上下文占窗口的比例，80% 起用警告色，95% 起用错误色。窗口大小取 `models.list` 当前模型的 `contextWindow`。上下文未知显示 `–`，窗口大小未知显示 `124K/–`，圆环为空。没有 `usage` 时整组不显示。
  - 数字格式与上游相同：Token 复用 `format_context_window`，`0` 显示 `0`；费用小于 1 美分为 `<$0.01`，小于 100 为 `$0.42`，小于 1000 为 `$123`，更大为 `$1.2K`。
  - 点上下文按钮打开 Session Info 的 Overview；已经打开就切过去，不再开一个。另外两项只是文字，不能点。读屏名称用上游的说法（"上下文：已使用 124,000 / 1,000,000 个 Token"等）。
- [x] **B9 悬浮 Dock 与渐隐** — 对照 `ChatDock`
  - 对话区一直延伸到 Composer 顶边，Dock 浮在它上面，底边距 Composer 顶边 8，与 Composer 左右对齐。对话底部预留 52，滚到底时最后一条消息在 Dock 上方。
  - 对话区底部画 64 高的渐隐，从透明到底色，右侧留出 10 给滚动条，在内容之上、Dock 之下，不挡点击。回到底部按钮移到 Dock 上方 8。贴底、阅读位置、划词滚动的行为不变。
  - 胶囊高 24、圆角 6、左右内边距 8，实心底色加 1 px 分割线，间距 6：
    - 左侧子 Agent：三个 4×4 方点（间距 1，颜色 `#4d97bf`、`#ee8f87`、`#f4bf4f`，加到 `theme.odin`）加文字。有运行中的写 `Subagents · 2 running`，否则写总数 `Subagents · 8`；有失败的再加 `· 1 failed`，用错误色。只有一个时用它的名字代替 `Subagents`，没在运行也没失败时只写名字。点击打开 Session Info 的 Tasks，规则同 B8。没有子 Agent 时不显示。
    - 右侧提权：闪电图标加位置数，主文字色，大于 0 才显示，点击去经典模式。
    - 右侧 Share：画板的 `user-plus` 图标加文字，点击去经典模式，取代现在的图标按钮。
  - 有子 Agent 在运行时三个点依次变淡（周期 1.4 秒，依次晚 0.15 秒，最淡 0.35）。用现有的定时唤醒每 150 ms 换一次，不能每个垂直同步都出帧；窗口失去焦点或没有运行中的子 Agent 时静止，不请求帧。
  - `session.dock` 随当前会话订阅与退订，没有对话的页面不订阅。
- [x] **B10 文字** — 先写进 `i18n-tokens.json`，中文照上游 `translations` 的 `subagents.ts` 与 `transcript.ts`（"3 个正在运行"、"1 个失败"、"命中 97%"）。不再用到的 `composer.subagents_running.*` 删掉。
- [x] **B11 截图** — 中英文各一张：78 深色，Agent 运行中，三个胶囊、渐隐与全部数字；79 浅色分屏，Composer 不超过 560，单个子 Agent、上下文 85%；80 Composer 不超过 430，上下文 96%；81 选中文字后组字，以及输入框的右键菜单。旧截图里只有 Dock、底栏与对话底部应当变化，逐张确认。
- [x] **B12 测试**（`s6b_test.odin`，两个平台都测）
  - B1：选区正向与反向、跨行，取消后原文与选区不变，上屏一次撤销。B2：对一行混排文字逐字在左右半边双击，结果相同；折行行尾；对话、文件与 Diff 各一例。B4、B5 各动作。
  - B6：`⌥Enter` 发出的 `mode`；Composer 有内容、只有组字、为空三种情况下的 `Esc`；`Esc` 标注与实际行为一致。
  - B7–B9：fixture 解析、缺字段、换会话后不显示上一个会话的数字；各宽度断点；`0`、未知、80%、95%；数字格式的边界值；滚到底时最后一条消息在 Dock 上方；Dock 与渐隐不影响点击链接；动画期间每秒不超过 8 帧，停止后为 0。

#### S6-C 引用文件

文件：`plugin/protocol.ts`、`plugin/stream.ts`、`plugin/test/`；`odin/src/proto/stream.odin`、`engine.odin`、`ime/composition.odin`、`ui/widgets.odin`、`ui/board_chat.odin`、`ui/shell.odin`、`ui/menu.odin`、`ui/icons.odin`；`docs/i18n-tokens.json`、`odin/tools/visual_review/main.odin`；新增 `odin/src/s6c_test.odin`

协议字段见 [`protocol.md`](protocol.md) §2.7。按钮看 `Composer` 画板；画板里没有搜索列表，行为对照上游 `plugins/transcript/suggestions.tsx` 与 `plugins/files/file-source.ts`，样式用现有的 `Dropdown`。不改 C ABI、控制面消息与宿主。

S6-B 审查：宽度断点在 4 种分屏、2 种侧栏、420–1700 dp 的窗口里都与实际宽度一致；`Esc` 标注在 9 种状态下都与实际行为一致；S6-A 的随机操作重跑没有新问题。下面 C1–C3 是要修的，先做完再做新功能。

- [x] **C1 渐隐盖住窗格左边框**（复现）— 渐隐从窗格最左边画起，1 px 边框在 Composer 上方 64 dp 内逐渐消失，下面又恢复，看起来像断了一截。左侧让出边框的宽度，深浅主题、分屏左右两个窗格都看一遍。
- [x] **C2 命中率与费用没有读屏名称**（复现）— `##composer_cache_lbl`、`##composer_cost_wrap` 写了 `aria.label` 但没有角色，不会进入无障碍树。补上文字角色，测试直接查导出的树。
- [x] **C3 子 Agent 停下后的 1.5 秒会被反复推迟**（读代码发现）— `subscribeSessionDock` 每次收到列表都重新计时，哪怕数量没变。上游只在数量变化时重新计时，照此处理，测试覆盖"数量不变的推送不推迟"。
- [x] **C4 插件** — 按 §2.7 实现三处
  - 机器与目录用 `resolveSessionLocation`，路径用 `appendedPath`，引用在 `finally` 里释放。被取消的搜索不当作错误写日志。
  - `mentions` 的校验写成纯函数单独测试：位置不对、重叠、倒序、超过 100 项、`label` 含空格与中文、前面有表情符号（UTF-16 位置）。
  - `live.test.ts` 对真实 Pi：在临时目录里搜到文件与文件夹；发送带引用的消息后，条目正文是原来的文字，不含文件内容，`unreadMentions` 不存在；引用一个已删除的文件，条目带上它的 `label`。两端共用一份 `files.search.json` 与带 `unreadMentions` 的条目 fixture。
- [x] **C5 引用的表示** — 引用就是正文里的 `@路径`，另外按会话记住选过哪些文件，不在文本里插入特殊字符
  - 每个会话保存 `{label, machine, path}` 列表：同一个 `label` 以后选的为准，最多 100 个，超出时丢掉最早的。它跟会话走，不跟草稿走：发送失败、撤回排队消息、停止后放回的文字，仍能认出引用。
  - 正文里的 `@label` 在下面的条件下算引用：`@` 在行首，或前面是空白、开括号、引号、逗号分号、表情、中日文字符（规则照 Elanor `composer/editor/match.js` 的 `WORD_START`）；`label` 后面不是 ASCII 字母、数字、`_`、`-`、`/`、`\`，也不是后面还跟着字母数字的 `.`；有多个能匹配时取最长的。例如选过 `src/main` 后写 `@src/main.odin` 不算，`@src/main。` 算。
  - 改了 `label` 里的字就不再是引用，按普通文字发送；撤销回来又是引用。
  - 显示与发送用同一个过程的结果：看到高亮的就是发出去的。结果按内容版本缓存，静止帧不重算。发送时先去掉首尾空白再算位置，超过 100 处的按普通文字发送。
  - 高亮：强调色文字加强调色 12% 底色，圆角 3，不改变字宽，折行与点击位置不受影响。与选区重叠时按选区的颜色。
  - 光标紧跟在引用后面、没有选区时，`Backspace` 一次删掉整个引用；光标在引用前面时 `Delete` 相同。各算一步撤销。其他编辑仍按字进行。
- [x] **C6 搜索列表**
  - 只在已有会话的 Composer 里提供。Start 页与答复框里输入 `@` 没有反应。
  - 打开：输入 `@` 或 `＠`（中文输入法），位置符合 C5 的规则，并且 `@` 到光标之间没有空白或 `, ; : ! ? "` 及对应的中文标点。光标移出这一段就关闭。按 `Esc` 或点击外面关闭后，同一个 `@` 不再自动打开。组字期间不搜索，也不处理列表的按键。
  - 每次查询变化发一次 `files.search`，只认最近一次的结果。新结果到来之前保留上一次的列表；还没有任何结果时写"正在搜索…"。换会话、断线、打开其他弹层时关闭，之后到的结果丢弃，不弹错误提示。
  - 列表在 Composer 上方，左右与 Composer 对齐，盖住 Dock；底边距 Composer 顶边 6，最多 8 行，窗口矮时按可用高度减少，至少 3 行。每行：文件或文件夹图标、名称（主文字色）、所在目录（次级色，放不下时省略）。
  - `↑` `↓` 移动，到头后绕回；`Enter` 或 `Tab` 选中；鼠标可以点。打开时高亮第一项。`Shift+Enter` 仍是换行。
  - 正在等结果时按 `Enter` 或 `Tab`：先记下，结果到了选第一项；期间又改了查询就作废。不能把消息发出去。没有结果时显示"未找到结果"（`partial` 时写上游的"文件夹很大：搜索可能有所遗漏。"），这时 `Enter` 照常发送。搜索失败显示原因，`Enter` 也照常发送。
  - 选中后把 `@查询` 换成 `@label`，后面不是空白时补一个空格，光标在空格之后，算一步撤销。选文件夹就是引用文件夹。
  - 以 `/`、`~/`、`../` 开头的路径不逐级补全，这类用法去经典模式。
- [x] **C7 `@` 按钮** — 按画板放在 Composer 按钮行最左边，28×28，次级色，读屏名称"提及文件"。点击后在光标处插入 `@`（前面不符合 C5 的规则时先补空格）并打开列表，焦点留在输入框。断线时禁用。画板里它左边的附件按钮还没有接后端，不画。
- [x] **C8 没读到的引用** — 用户消息带 `unreadMentions` 时，在气泡下方加一行警告色小字："Pi 未能读取 a.md、b.md"。屏幕外条目的占位高度要算上这一行，滚动位置不能跳。
- [x] **C9 文字与截图** — 新文字先写进 `i18n-tokens.json`，中文照上游 `translations` 的 `files.ts` 与 `transcript.ts`。截图中英文各一张：83 深色，列表打开、高亮第二项，正文里已有一个引用；84 浅色窄窗口，未找到结果；85 发送后的消息带没读到的引用。逐张看按钮行与 Dock，旧截图里只有按钮行多出 `@`。
- [x] **C10 测试**（`s6c_test.odin`，两个平台都测）
  - C5：一张表覆盖前后边界、最长匹配、中文与表情、改字后失效、撤销恢复、100 处上限；发出的 `mentions` 位置用 UTF-16 逐项核对。随机编辑 5000 步，高亮范围始终等于重新计算的结果。
  - C6：结果乱序到达、换会话后到达、断线、等结果时按 `Enter`、无结果与失败时按 `Enter` 发送、`Esc` 只关列表不停止运行、全角 `＠`、组字期间不搜索。
  - 撤回排队消息与发送失败后，放回的文字仍是引用。
  - 列表打开后静止 1 秒为 0 帧；没有内存泄漏。

#### S6 收尾

文件：`odin/src/ui/mentions.odin`、`ui/shell.odin`、`ui/icons.odin`；测试加在 `odin/src/s6c_test.odin`

S6-C 审查：匹配规则、UTF-16 位置、换会话、断线、滚轮、窗口高 360 时的列表位置都没有问题，S6-A、S6-B 的探针重跑也没有新问题。下面是要修的，只修问题，不加功能。不改协议、插件、C ABI 与宿主。

- [x] **D1 列表开着时放回文字，选中会吃掉正文**（复现）— 输入 `hey @src`，列表开着，这时排队消息退回输入框，正文变成 `queued long message text\nhey @src`。按 `Enter` 选中后只剩 `queu@src/a.md `，中间的文字没了。发送失败放回、等结果时按过 `Enter` 的情况相同。原因是 `shell_pick_mention_item` 用打开时记下的 `trigger_start`，而 `shell_put_back_draft` 改了正文没有重新同步。
  - 选中的那一刻按当前正文与光标重新找一次 `@`（`mention_find_active_trigger`）。找不到，或者查询与列表对应的查询不同，就关闭列表，正文一个字也不改。
  - 任何途径改了 Composer 的正文、光标或选区，都要重新同步列表。建议按"内容版本 + 光标 + 选区"统一判断一次，不要再逐处补调用。`dismissed_trigger_start` 也是旧位置，放回文字后要跟着移动，不能让刚按 `Esc` 关掉的列表又打开。
- [x] **D2 拖选时列表不关**（复现）— 列表开着，从末尾按住往左拖出选区，列表还在；按 `Enter` 得到 `hello world @src/a.md @src`。有选区时列表必须关闭，拖动过程中也一样。
- [x] **D3 光标回到已有引用时弹出列表**（复现）— 选好 `@src/a.md` 后按一次 `←`，光标紧跟在引用后面，列表又打开：`↑` 不再移动光标，`Enter` 不发送，而是把引用换成搜索到的第一项。鼠标点进引用、`Backspace` 删掉引用后面的空格也一样。
  - 光标在一个已识别的引用里（包括紧跟其后）时，只有打字与输入法上屏能打开列表。移动光标、点击、删除、撤销、粘贴都不打开。
  - 已经打开的列表不受影响：记住过 `src/` 时继续输入 `@src/`，列表照常留着。
- [x] **D4 后面已有空格时，光标停在空格前**（复现）— 在 `see | please` 里选中文件后接着打字，得到 `@src/a.mdand please`，引用失效。后面紧跟空格或制表符时，光标移到它后面，不补空格；后面是换行时补一个空格。仍算一步撤销。
- [x] **D5 组字与列表**（复现）
  - 等结果时按过 `Enter`，接着开始组字，结果到了仍会选第一项。开始组字就作废这次选中。
  - 组字时用鼠标点一项，正文换成了引用，组字却还在进行。先通知宿主取消组字（`shell_cancel_ime_composition`），再替换，未上屏的拼音不保留。
- [x] **D6 `@` 按钮重复插入**（复现）— 按 `Esc` 关掉列表后再点按钮，正文变成 `@ @`。光标正好在一个能触发的 `@` 后面、还没有查询文字时，按钮只重新打开列表。
- [x] **D7 `@` 图标缺口方向不对** — 设计稿的图标外圈半径 10，从右侧中点逆时针画到右下，缺口在右下；内圈半径 4，右侧竖线从 `(16,8)` 到 `(16,13)`，再用半径 3 的弧接到外圈。现在外圈半径 7.6，缺口在右上，看起来像刷新图标。按 `Icons` 画板的 `at-sign` 重画。
- [x] **D8 测试** — D1–D6 每条按上面的步骤写用例，两个平台都测，核对正文、光标、列表状态与发出的 `transcript.send`。另加一条随机测试：5000 步里混合打字、移动光标、拖选、组字、放回文字、结果到达与选中，每次选中后，除了 `@查询` 变成 `@label` 与补的一个空格，其他文字不变。截图只应有 `@` 图标变化。

#### S6 第二次收尾

文件：`odin/src/ui/mentions.odin`、`ui/shell.odin`；测试加在 `odin/src/s6c_test.odin`

S6 收尾审查：D1–D7 用原来的步骤重跑都已修好，D8 的随机测试换 8 组种子共 4 万步没有丢字，截图只有 `@` 图标变化。还剩两处，只修这两处。

- [x] **E1 列表会自己弹出来**（复现，D1 带入）— `shell_layout_and_build`、`shell_put_back_draft`、`shell_sync_composer_draft` 里的统一同步也能打开列表。发送 `mail @bob` 失败后文字放回，列表自己打开，用户按 `Enter` 想重发，`@bob` 却被换成搜索到的第一项。按 `Esc` 关掉列表后换会话再回来、关掉命令面板、窗口重新获得焦点，也会自己打开并发出搜索。
  - 只有用户在 Composer 里的操作能打开列表：打字、输入法上屏、粘贴、删除、撤销与重做、移动光标、点击、`@` 按钮，D3 的限制照旧。
  - 放回文字、换会话、重新连上、关闭弹层、重新获得焦点、每帧的同步，只能更新或关闭已经打开的列表。
- [x] **E2 引用后面打句号会弹出列表**（复现）— 选好 `@src/a.md`，删掉后面的空格，输入 `.`，列表打开并显示正在搜索；这时按 `Enter` 不发送，要按两次。`@` 已经是一个识别出的引用、光标又在它的末尾之后时，不打开列表。继续输入字母让它不再是引用（例如 `@src/main` 变成 `@src/main.o`）时，照常打开。已经打开的列表不受影响。
- [x] **E3 测试** — 两条各按上面的步骤写用例，两个平台都测，核对列表状态、`files.search` 的次数与发出的 `transcript.send`。已有用例不放宽；如果有用例依赖"自己弹出"，写明是哪一条再改。

### S7 Files / Changes

文件：`plugin/protocol.ts`、`plugin/stream.ts`；`odin/src/proto/`、`ui/board_review.odin`、`ui/virtual_lines.odin`、`ui/selection.odin`

- [x] 目录懒加载、展开与折叠、面包屑返回、上行到可达边界（G8）。路径菜单按平台显示：macOS `/Users/…`，Windows `C:\Users\…`，主目录内仍写 `~/…`。
- [x] 二进制与过大文件显示说明；去掉 80 行上限。
- [x] `Split` 并排布局；按提交筛选。

**完成标准**：对含新增、删除、重命名与二进制文件的真实改动，与经典模式逐项一致。

S7 分三轮加收尾：

| 轮次 | 内容 |
| :--- | :--- |
| S7-A | 协议 §2.8 的插件部分；Files 窗格：树、面包屑、路径菜单、隐藏文件、链接 |
| S7-B | S7-A 的修复；Changes 窗格按稿子重做：每个文件一段差异，Branch 范围有提交列表与文件树，按提交筛选 |
| S7-C | S7-B 的修复；`Unified / Split` 并排布局，窄窗格里导航收成一条，点差异的路径在 Files 窗格打开文件 |

稿子里有、S7 不做的，界面上不出现对应的控件：

- 上传（`Upload here…`）：要先给两端宿主加文件选择的接口。
- 评审评论与线程、提交区间与 `Shift` 选择：见 §10 第 4 项。
- 代码着色：S5 的代码块、文件查看器与差异现在都是单一颜色，三处一起做，见 §10 第 8 项。

包含 100 个以上文件的新建文件夹仍然只列一行，不能展开，看里面的文件去经典模式。

#### S7-A 数据面与 Files 窗格

文件：`plugin/protocol.ts`、`plugin/stream.ts`、`plugin/test/`；`odin/src/proto/stream.odin`、新增 `odin/src/proto/paths.odin`；`odin/src/subscriptions.odin`、`engine.odin`、`ui/board_review.odin`、`ui/shell.odin`、`ui/menu.odin`、`ui/icons.odin`、`ui/i18n.odin`；`docs/i18n-tokens.json`、`odin/tools/visual_review/main.odin`；新增 `odin/src/s7a_test.odin`

协议字段见 [`protocol.md`](protocol.md) §2.8。画板看 `FilesPane` 与 `PathMenu`，行为对照上游 `plugins/files/` 的 `files-pane.tsx`、`files-tree.tsx`、`crumbs.tsx`。不改 C ABI、控制面消息与宿主。这一轮不改 Changes 的界面。

**插件**

- [x] **A1 `files.tree`、`files.list`、`files.info`** — 按 §2.8 实现
  - 两处读目录用同一个过程：等首次读取完成、用 `more` 补到上限、投影条目、读失败的处理都只写一份。引用与监听在 `finally` 或 teardown 里释放，取消时不再继续取下一页。
  - `home` 与 `reach` 单独读，读不到、读得慢都不影响列表。
- [x] **A2 `git.status` 与 `git.patch`** — 按 §2.8 实现
  - 范围的选择写成一个纯函数单独测试：`auto` 有无未提交更改、只有未提交更改、`commit` 有效、`commit` 已不在列表里、空仓库。
  - 重读合并与 `rev` 用可控时序的 mock 测：重读途中来两次活动只多读一次；内容相同也推送，`rev` 递增；退订后不再推送。
- [x] **A3 真实 Pi 测试**（`live.test.ts`）— 在会话的工作目录里建真实的仓库与目录，不用 mock 代替
  - git：一个基准分支加一个功能分支，包含修改、新增、删除、重命名并改一行、二进制、只改文件权限、文件名含空格与中文、末尾没有换行，另有未提交的修改和未跟踪的文件。核对 `auto`、`branch`、单个 `commit` 三种列表；逐个文件读 `git.patch`，与在同一目录直接运行 `git diff` 的结果相同；重命名的文件只有一行增删，不是整份新增。
  - files：超过 200 项的目录能读全；隐藏文件的开关；指向文件、指向目录、已失效的三种链接；没有权限的目录返回错误；会话目录之外的上级目录可以读到。
  - 只有读权限的成员带上 `reach`，读 `reach` 之外的目录得到上游的错误原文。
  - 生成两端共用的 fixture：扩展后的 `files.tree`、`files.list`、`git.status`、`git.patch`（重命名加修改）。临时目录的真实路径与用户名不能进 fixture，照现有做法替换。
  - 1.10.0 的包由主会话验证。

**Files 窗格**

- [x] **A4 路径** — `proto/paths.odin`，规则照上游 `full-paths.ts` 的 `pathParts`、`pathOf`、`pathBelow`、`parentPath`
  - 按路径自己的写法判断系统，不看宿主平台：在 Mac 上连 Windows 机器时显示 `C:\…`。支持 POSIX、盘符、`\\server\share`，以及 Windows 路径里混用的 `/`。名字按原样比较，不忽略大小写。
  - 现有的 `files_can_go_up`、`files_parent_path`、`strip_trailing_sep` 改用它，不再各写一套。
- [x] **A5 文件树**
  - 顶层是当前根目录。点文件夹原地展开或折叠，不再切换整个列表；展开时才发 `files.list`。折叠时连同它下面已展开的一起收起。
  - 展开状态按完整路径记在会话里，换根目录后仍在，换会话时清空。只有上级都展开的目录才显示、才请求。
  - 每个目录各自有读取中、失败、空三种行：读取中写"加载中"，失败显示原因加"重试"，点这一行重新读这个目录，空目录写"此文件夹为空"。超过上限的，在末尾写还有多少项没显示。
  - 结果只在会话、`hidden` 与该目录最近一次请求都对得上时采用，折叠后到的丢弃。断线后不能停在"加载中"。
  - 根目录的新快照到来时，把当前显示着的已展开目录都重读一遍，旧内容留在屏幕上直到新的到来。刷新按钮、重新连上、窗格重新显示、切换隐藏文件都走这一条，不各写一遍。
  - 尺寸按画板：行高 26、圆角 4；文件夹左侧内边距 `6 + 14 × 层级`，先箭头后图标；文件没有箭头，再加 18。箭头折叠时向右，展开时向下。当前打开的文件用 `tint-12` 底色加中等字重。
  - 一个目录可以有 2000 项，几个目录同时展开就更多。只给可见的行建控件；展平后的行只在内容或展开状态变化时重算，静止帧不重算。
- [x] **A6 面包屑与路径菜单**
  - 头部最左是"上级文件夹"按钮：打开的文件夹图标加向下箭头，高 24。后面是面包屑：主目录之内从 `~` 开始，之外从根（`/`、`C:\`）开始；每一级可点，最后一级是当前目录，不可点。
  - 放不下时从左边省略，用 `…` 代替，最后一级始终可见；最后一级自己也放不下时截断。
  - 现有的"返回上级"按钮去掉。刷新与在经典模式中打开留在右侧。
  - 点按钮打开菜单，样式用现有的玻璃菜单：标题"上级文件夹"，从当前目录（带勾）逐级到最外层，写完整路径，路径长时菜单加宽，最宽不超过窗口，再长从中间省略。分隔线之后是"工作文件夹"（已经在那里时禁用）、"显示隐藏文件"（已显示时写"不显示隐藏文件"）。上传不出现。
  - 有 `reach` 时，面包屑与菜单都止于包含当前目录的最外层可达目录；没有时可以一直到根。S2 的"最高到会话工作目录"由此取代，`engine_test.odin` 里 K4、L5 的相关断言改成新规则，在报告里列出改了哪几条。
  - 键盘：`↑` `↓` `Enter` `Esc` 与现有菜单相同。换会话、断线、窗格隐藏时关闭。
- [x] **A7 链接、刷新与查看器**
  - 链接用单独的图标（`Icons` 画板里的 `link`，没有就按 Lucide 的路径画）。点击先发 `files.info`：是目录就把它设为根目录，是文件就打开解析后的路径，失败时在右侧显示原因与重试。只认最近一次点击，换会话后到的丢弃。
  - 刷新时同时重读右侧打开的文件：旧内容与滚动位置保留到新内容到来，内容没变就什么都不动。现在的刷新只重读目录。
  - 查看器标题按画板改为一行斜体、次级色的文件名，完整路径放进 `aria.label`，去掉语言标签。
- [x] **A8 文字与截图**
  - 新文字先写进 `i18n-tokens.json`，中文照上游 `translations` 的 `files.ts`。用不到的键（例如 `files.up_folder`）一并删掉。
  - 截图中英文各一张：86 深色 macOS，展开两层、打开一个文件、面包屑在主目录内；87 浅色 macOS，路径菜单打开；88 深色 Windows，路径菜单打开，路径为 `C:\Users\…`；89 浅色，一个目录读取失败、一个为空、一个还有未显示的项。26、27 会随之变化，其他旧截图不应变化。
- [x] **A9 测试**（`s7a_test.odin`，两个平台都测）
  - A4 用一张表覆盖两种系统、根目录、尾部分隔符、混用分隔符、前缀相同的兄弟目录（`/repo` 与 `/repo2`）、`~` 边界、主目录就是根目录。
  - A5：展开、折叠、再展开；结果乱序、换会话后到达、折叠后到达；失败后重试；断线重连；切换隐藏文件；刷新期间旧内容还在。
  - A6：有无 `reach` 的边界；窄窗格的省略；菜单每一项的动作与禁用状态。
  - 5 个目录各 2000 项全部展开：每帧控件数有上限，能滚到最后一行，静止 1 秒为 0 帧，没有内存泄漏。
  - 随机操作 3000 步（展开、折叠、换根、切换隐藏、结果乱序到达、断线重连）：显示的行始终等于按当前状态重新计算的结果。

#### S7-B Changes 窗格与 S7-A 修复

文件：`odin/src/proto/stream.odin`、新增 `odin/src/proto/patch.odin`；`odin/src/subscriptions.odin`、`engine.odin`、`ui/board_review.odin`（Changes 部分可以拆到新文件 `ui/board_changes.odin`）、`ui/virtual_lines.odin`、`ui/selection.odin`、`ui/shell.odin`、`ui/i18n.odin`；`plugin/stream.ts`、`plugin/protocol.ts`、`plugin/test/`；`docs/i18n-tokens.json`、`odin/tools/visual_review/main.odin`；新增 `odin/tools/patch_cases/`、`odin/src/s7b_test.odin`

画板看 `ChangesPane` 与 `CodingBranch`，行为对照上游 `plugins/vcs/` 的 `changes-pane.tsx`、`file-section.tsx`、`file-tree.tsx`、`tree-model.ts`、`patch.ts`。不改 C ABI、控制面消息与宿主。先做修复（B1–B7），再做 Changes（B8–B15）。

**先修 S7-A 的问题**（审查 `78c053d` 发现）

- [x] **B1 文件树滚动后变短，大半是空白**（复现）— 滚到第 40 行，刷新后目录只剩 35 项：可视区能放 27 行，只画出 6 行，并且不再出帧，直到下一次鼠标移动。原因是用裁剪前的 `scroll.y` 计算可见行。先按新的总高度夹住滚动位置，再算可见行。折叠大目录、切换隐藏文件、结果变少都走这一处。B10 的差异列表也用同一个办法。
- [x] **B2 面包屑在每次刷新和换目录时闪一下**（复现）— 插件的 `snap` 从不带 `home` 与 `reach`，它们随后才用 `replace_tree` 补上，而 Odin 收到 `snap` 就清空：`~ › Projects › app` 先变成 `/ › Users › dev › Projects › app`，再变回来；回到工作目录时还会闪过"工作文件夹"四个字。只有读权限的用户在这段时间里能看到边界以外的上级目录。
  - 协议已改（[`protocol.md`](protocol.md) §2.8）：新增 `access`，没有 `home` 或 `access` 只表示还没读到，沿用同一会话上一次的值。两端按新规则实现。
  - 换目录的读取期间，面包屑直接显示目标目录；目标是工作目录时用已知的 `files_root_path`。
  - S7-A 的测试在 `snap` 里直接带 `home`，真实插件不会这样发，所以没测出来。改成真实的顺序：`snap` 不带，再用 `replace_tree` 补上。
- [x] **B3 迟到的链接结果把用户拉走**（复现）— 点链接之后又从菜单去了别的目录，链接的结果回来时仍然会改根目录。换根目录、打开别的文件时，取消还没回来的链接请求。点刷新时，失败的链接重新查一次；现在错误会一直留着。
- [x] **B4 重试没有反馈**（复现）— 曾经读成功的目录刷新失败后，点"重试"或收起再展开，仍然显示旧的错误，直到结果回来。重新请求时立即离开失败状态：有旧内容就显示旧内容，没有就显示"加载中"。
- [x] **B5 刷新打开的文件会跳回开头**（复现）— 内容有变化时滚动位置归零。同一个路径保留滚动位置，超出新长度时停在末尾；只有换文件才回到开头。
- [x] **B6 `git.status` 会漏掉一次更新**（读代码发现）— 插件先读仓库、发 `snap`，然后才开始监听 `activity`。这中间结束的一轮对话不会触发重读。先开始监听，首次读取期间来的活动在 `snap` 之后补读一次。
- [x] **B7 小问题**
  - 文件名含 `###` 时，两个这样的文件会合成一行，点了也没反应（复现）：`###` 在控件 ID 里有特殊含义。凡是用路径做 ID 的行都改用不受内容影响的键，不只改这一处。
  - 英文的 `files.more_hidden.*` 在 196 宽的树里放不下，改短，例如 `2537 more not shown`。
  - 删掉只有测试在用或没人用的代码：`files_can_go_up`、`files_parent_path`、`path_from_home`、`Files_Tree_State.prev_scroll_y` 等，相关断言改测实际在用的过程。

**Changes 窗格**

- [x] **B8 数据**
  - Odin 解析 §2.8 的 `git.status` 字段。订阅参数增加 `auto` 与 `commit`：用户没选过范围时用 `auto`，选过之后按会话记住所选的范围。界面高亮的是结果里实际使用的范围与提交，不是请求的。所选提交已经不在时，回到"全部更改"并清掉这次选择，之后的重读不能又跳回去。
  - 停止订阅 `git.diff`，差异改用 `git.patch`。Odin 里只为 `git.diff` 服务的状态、解析与测试一并删掉；插件的 `git.diff` 不动。
- [x] **B9 差异解析** — `proto/patch.odin`，规则照上游 `patch.ts` 的 `parsePatch`
  - 得到说明（二进制、重命名、复制、权限变化、新增、删除）、`@@` 行与代码行；每行有旧行号、新行号，以及"末尾没有换行"的标记。
  - 只保存一份原文，行里记录字节范围，不逐行克隆。
  - 新增 `odin/tools/patch_cases/`，做法与 `markdown_cases` 相同：用上游的 `parsePatch` 生成对照用例，存成 `plugin/test/fixtures/patch.cases.json`，Odin 逐条比较。用例至少包括：普通修改、多段、新增、删除、重命名加修改、只重命名、只改权限、二进制、末尾没有换行（一侧与两侧）、含空格与中文的文件名、内容行本身以 `+++`、`---`、`@@`、`diff --git` 开头、被截断、`\r\n` 换行。
- [x] **B10 按需读取差异**
  - 展开着的一段，在可视区上下各一屏以内停留 150 ms 才请求；快速滚过的不请求。用现有的定时唤醒，等待期间不出帧。
  - 同时最多 4 个请求，其余排队，离开附近的从队列里拿掉，离可视区近的先发。
  - 每次 `git.status` 的 `snap` 与 `replace_git` 都算一次新的读取：范围没变时，旧差异留在屏幕上，附近的重读，远处的等靠近再读。原文没变就什么都不动，滚动位置与选区保留。
  - 结果用"会话 + 机器 + 根目录 + 范围 + 路径 + 该文件最近一次请求"核对，对不上的丢弃。断线时未完成的请求作废，重新连上后自动重读，不能停在"加载中"。
  - 失败的一段写原因与"重试"，不影响其他文件。
- [x] **B11 每个文件一段**
  - 按列表顺序，每个文件一段：头部高 32，折叠箭头、等宽路径、状态标签（修改过的不显示标签）、增删行数、"已查看"按钮；下面是 `@@` 行（高 22）与代码行（12/20，两列行号各 38，符号列 14，自动换行）。现在左侧的 2 dp 色条去掉。二进制文件不显示增删行数。
  - 滚动时当前这一段的头部贴在可视区顶部，下一段的头部上来时把它顶出去。贴顶的头部可以点，读屏只读到一个。
  - "已查看"按上游：打开后这一段收起，再点一次或点箭头恢复。它与折叠状态按路径记在会话里，换范围后仍在，换会话时清空，不发给服务端。
  - 超过 2000 行改动的文件默认折叠。原文超过 256 KB 时先写"此差异较大（N KB）"和"显示差异"，点了才显示。
  - 说明文字：重命名写"重命名自 …"；二进制、只改权限或名称、被截断（`cut`）各用现有的键。不能出现空白的一段。
  - 只给可见的行建控件。差异加载、折叠或展开改变了可视区上方的高度时，调整滚动位置，屏幕上的内容不跳。
- [x] **B12 未提交范围** — 按 `ChangesPane` 画板：文件列表在最上面，与差异在同一个滚动区里。每行是图标、路径、增删行数，没有状态标签。点一行滚到它的那一段；周围的差异还在加载、高度在变时，这一段保持在顶部，直到用户自己滚动。折叠着的会展开，"已查看"的保持原样。
- [x] **B13 分支范围** — 按 `CodingBranch` 画板：左侧导航宽 212，与右侧的差异各自滚动
  - 提交：第一行"全部更改"与提交数量；下面是最新的 5 个提交，每个两行（标题；短哈希、作者与相对时间），再下面是"显示全部 N 个提交"。`commitsCut` 时在末尾写"更早的提交未列出。"。点一个提交只看它。`Shift` 选区间不做，所以画板里关于 `Shift` 的提示不显示。
  - 文件树：文件夹在前、文件在后，各按名称排序，只含一个文件夹的连续层级合成一行。文件夹行高 24，文件行高 26，缩进每层 12。点文件夹折叠，点文件与 B12 的点一行相同。
  - 超过 100 个文件时，右侧不再列出全部，写"更改的文件很多：在文件列表中选择一个以查看其差异。"，点哪个显示哪个。未提交范围超过 100 个文件时，也改用左侧导航，只有文件树，没有提交。
- [x] **B14 头部、汇总与选择**
  - 分支名为空时写"分离头指针"，没有基准分支时在头部下面写"未找到基准分支"。
  - 文件数量把 `folders` 里的文件也算进去，与上游一致。新建文件夹的一行保留在列表与树里，写明文件数量，不能点。
  - 选择文字限制在一个文件的差异之内，拖出去时停在这一段的边界。全选选中当前这一段。复制的内容与现在相同，不含行号与符号。差异重读后原文没变时选区保留，变了就清除。
  - `Unified / Split` 切换是 S7-C 的内容，这一轮不出现。
- [x] **B15 文字、截图与测试**
  - 中文照上游 `translations` 的 `vcs.ts`。
  - 截图中英文各一张：90 深色 macOS，未提交范围，两个文件；91 浅色 macOS，分支范围，提交与文件树都有内容；92 深色 Windows，滚到第二段中间、头部贴顶，有一段"已查看"；93 浅色，重命名、二进制、只改权限、过大、读取失败各一段；94 深色，超过 100 个文件并选中一个。24、25、73 等旧的 Changes 场景会变化，改成新的数据面，报告里列出全部变化的截图。
  - 测试（`s7b_test.odin`，两个平台）：B1–B7 每条一个回归测试；请求的数量上限、停留时间、排队次序与取消；重读时旧内容还在；结果乱序、换范围、换提交、换会话后到达；断线重连；滚动位置在上方内容变高时不动；点文件后保持在顶部；贴顶头部的点击；提交消失；100 与 101 个文件的边界；选择与复制。
  - 100 个文件共 5 万行全部加载：每帧控件数有上限，能滚到最后一行，静止 1 秒为 0 帧，宽度不变时不重新折行，没有内存泄漏。
  - 随机操作 3000 步（换范围与提交、重读、折叠、已查看、滚动、结果乱序或失败、断线重连）：每一步之后各段的顺序、高度之和与可见行都等于重新计算的结果，同时进行的请求不超过 4 个。

#### S7-C 并排差异、窄窗格与 S7-B 修复

文件：`odin/src/ui/board_changes.odin`、`selection.odin`、`shell.odin`、`panes.odin`、`i18n.odin`；`odin/src/proto/patch.odin`；`docs/i18n-tokens.json`、`odin/tools/patch_cases/`、`odin/tools/visual_review/main.odin`；新增 `odin/src/s7c_test.odin`

不改插件、协议、C ABI、控制面消息与宿主。先做修复（C1–C10），再做新功能（C11–C16）。

**先修 S7-B 的问题**（审查 `8b15080` 发现）

- [x] **C1 切换范围再切回来，差异一直停在"加载中"**（复现）— 未提交范围里有 4 个请求在途时切到分支，结果在新的 `snap` 之前回来，再切回未提交：这 4 段永远是"加载中"，还占满 4 个名额，之后任何文件都不再请求。原因是对不上的结果直接返回，没有清掉在途状态。结果或错误无论能不能用，都要结束那次请求；不能用的回到"未读"，靠近时重新请求。
- [x] **C2 分支范围每次刷新都可能清空并回到开头**（复现）— Agent 开始改文件或提交一次，范围的终点就会变（`c5` → `working`）。现在把它当成换了范围：差异全部丢掉、写"加载中"、滚动归零。
  - 会话、机器、根目录、范围与所选提交都没变，只有 `from`/`to` 变化时，按同一范围的刷新处理：旧差异留着，附近的重读，折叠、滚动、大文件的"显示差异"与超过 100 个文件时选中的那个都保留。
  - 用旧 `from`/`to` 发出的请求作废后重新请求。原文没变时选区保留。
- [x] **C3 在贴顶头部上收起，会跳过下面的文件**（复现）— 读到第 5 个文件中间时点头部的"已查看"，这一段收起，滚动位置不变，屏幕直接落到第 6 个文件的中间。从头部收起（箭头或"已查看"）时，如果这一段的开头已经滚出顶部，就把它的头部留在顶部，下一个文件紧接在它下面。
- [x] **C4 同一段里上方的内容变化时，正在读的行会跳**（复现）— 现在只按"段"固定位置。开头多了 10 行，屏幕上的文字就下移 10 行。改成固定到顶部的那一行：重读之后找到同一行，改变宽度之后回到同一行，都留在原来的高度；这一行已经不存在时用它后面最近的一行。
- [x] **C5 失败的一段在刷新后不会重读**（复现）— 失败后滚开，再刷新，回来时仍然是旧的错误。新的读取到来时，把失败的段恢复成"未读"。
- [x] **C6 只有新文件夹时，下面写着"没有更改"**（复现）— 上面的列表明明有一个 120 个文件的新文件夹。`folders` 不为空时，在差异区末尾写一行说明，请用户到经典模式查看；中文"包含大量文件的新文件夹，请在经典模式中查看。"。不用上游的 `foldersInList`，那句话让用户在列表里选文件，而这里不能展开。
- [x] **C7 点文件后不能拖选到屏幕外**（复现）— 文件保持在顶部期间，在差异里按住拖到底边，不会自动滚动，因为每一帧都被拉回去。在差异区按下鼠标就结束保持，与上游相同。
- [x] **C8 键盘抢走了别处的操作**（复现）
  - 点过一次差异，再到输入框里打字，按 `⌘A` 选中的是差异，不是刚打的字。在输入框里输入、移动光标或编辑之后，`⌘A` 归输入框。
  - 当前窗格是聊天时，`PageDown`、方向键仍然滚动 Changes。只在当前窗格就是 Changes 时才处理。
- [x] **C9 点已经高亮的范围会闪一次"加载中"**（复现）— 自动选中的就是"未提交"时，用户再点它，内容被清空、滚回开头。结果里的范围与提交和所点的一致时，只记住这次选择，内容原样保留。
- [x] **C10 小问题**
  - 贴顶的头部右侧少了 12，露出下面的差异底色（截图 92）。头部的底色铺满整宽，滚动条仍然可见、可拖。
  - 路径放不下时被截掉的是文件名（截图 24）。照上游的 `PathText`：文件夹部分用次要颜色，先截文件夹；文件名只有自己也放不下时才截。文件列表里的路径同样处理。
  - 导航底部"还有更多已更改的文件未列出"只露出一半（复现）：可滚动的高度没有算上它。
  - 行号有 5 位以上时超出列宽（复现）。列宽按这个文件最大的行号计算，最小仍是 38。
  - 请求的先后用"段中点到可视区中点"的距离，屏幕上的长文件会排在屏幕外的短文件后面（读代码发现）。与可视区相交的一律在前。
  - 箭头与"已查看"按钮的读屏名称带上文件路径，否则每一段读出来都一样。

**并排与窄窗格**

- [x] **C11 切换控件** — 照 `ChangesPane` 画板，头部右侧、刷新按钮左边：`Unified / Split` 分段控件，尺寸与下面的范围控件相同。默认 `Unified`。选择在这次运行里对所有会话有效，不保存，不发给服务端。
- [x] **C12 配对规则** — 照上游 `diff-lines.tsx` 的 `splitRows`：没变的行两边都有；一段连续的删除与紧跟着的新增逐行配对，多出来的一侧留空；新增之后又出现删除时，开始新的一组。
  - `odin/tools/patch_cases/gen.mjs` 从上游源码里取出 `splitRows` 的函数文本，去掉类型后执行，给每条用例加上配对结果；取不到就报错退出，不能手抄一份。Odin 逐条比较。
- [x] **C13 并排绘制**
  - 左右各占一半，中间一条细线。每半是行号（38，规则同 C10）、符号 14、代码，两边各自换行，这一行的高度取两边较高的。`@@` 行横跨整宽。空的一侧铺次要底色，透明度 0.4。
  - 与现在一样只给可见的行建控件，换行结果按内容、宽度与布局缓存。切换布局时按 C4 固定顶部那一行。
  - 重命名、二进制、过大、失败等说明与 `Unified` 相同。
- [x] **C14 并排时的选择** — 选区只在按下的那一侧，拖到另一侧也不跨过去；复制只含这一侧的行，空的一侧不产生空行。`⌘A` 选中当前这一侧，没有点过时选新的一侧。切换布局时清除选区。
- [x] **C15 窄窗格** — 窗格宽度小于 560 时，分支范围与超过 100 个文件时的左侧导航收成顶部一条，高 32：箭头、"提交和文件"，右边是当前选中的文件或提交
  - 点开后导航显示在差异上方，最高占剩余高度的 60%，自己滚动。选了文件就收起，选提交不收起。
  - 没有手动开关过时：超过 100 个文件且还没选、或当前范围没有文件时展开，其他情况收起。换范围后回到这条规则。
  - 窗格变宽后恢复左右两栏。未提交范围且不超过 100 个文件时没有导航，不受影响。
- [x] **C16 从差异打开文件** — 点一段的路径，在 Files 窗格打开这个文件（悬停时文件名加下划线，提示"打开文件"）。完整路径用 `path_appended(git_root, path)`，不能自己拼分隔符。Files 树的根目录不变。已删除的文件照样打开，由 Files 窗格显示读取失败的原因。
- [x] **C17 截图与测试**
  - 截图中英文各一张：95 深色 macOS，并排，含配对、一侧为空与换行；96 浅色 Windows，并排并有一侧的选区；97 深色，窄窗格收起；98 浅色，窄窗格展开。24 与 92 会变化。报告里列出全部变化的截图，包括只有局部变化的。
  - 测试（两个平台）：C1–C10 每条一个回归测试，用真实插件的消息顺序。
  - 扩充 S7-B 的随机操作测试：加入切换布局、改变宽度、`from`/`to` 变化、结果在换范围之后到达；每一轮最后把所有请求都答完，可视区附近不能还有"加载中"，在途数为 0。
  - 100 个文件共 5 万行在并排布局下：控件数有上限，静止 1 秒为 0 帧，宽度不变时不重新折行，没有内存泄漏。

#### S7 收尾

文件：`odin/src/ui/board_changes.odin`、`board_review.odin`、`selection.odin`、`shell.odin`；测试加在 `odin/src/s7c_test.odin`

S7-C 审查：C1–C17 用原来的步骤重跑都已修好；1008 种窗口尺寸、分栏与侧栏组合下，算出的宽高与实际一致，都能滚到最后一行；并排的配对、换行、选区与复制没有问题。下面是要修的，只修问题，不加功能。不改协议、插件、C ABI 与宿主，截图不应变化。

- [x] **D1 重复的行会定位错**（复现，C4 带入）— 新增的文件里，顶部那一行是空行或 `}` 时，开头多了 10 行，正在读的内容会跳走：50 个起始位置里 17 个错，最多差 12 行。随机增删 120 次里也有 18 次。原因是先按"行号和内容都相同"找，文件里有很多内容相同的行，刚好有一行落在原来的行号上。
  - 收到新的差异时，旧的那份还在，直接比较两份的行（种类、增删与内容，不看行号）：先去掉相同的开头与相同的结尾，落在这两部分里的行可以准确对应；落在中间的，选前后相邻行相同最多的那一行，一样多时选离原来位置最近的。找不到时仍用它后面最近的一行。
  - 只在内容变化时计算一次，5 万行也不能卡顿；平时滚动保持现在的快速路径。
- [x] **D2 贴顶头部留下一块不能选字的区域**（复现，C10 带入）— Changes 滚动到有贴顶头部时，点路径打开文件，Files 正文里同一位置有 32 高的一条按住拖动没有反应。`last_sticky_header_rect` 只在画 Changes 时更新。只要这一帧没有画出贴顶头部，它就必须是空的，包括切换标签、换路由与显示各种空态时。`last_diff_scroll_rect` 同样处理。
- [x] **D3 切换标签后丢失阅读位置**（复现）— 在差异里点路径打开文件，再回到 Changes，回到了开头（1200 → 0）；从 Files 切走再回来，文件正文与目录树也都回到开头（900 → 0、700 → 0）。聊天已经能恢复，这几处照样处理：差异区、左侧导航、文件正文、目录树，重新出现的第一帧就在原来的位置。
  - 差异与正文期间有更新时，差异仍按 D1 固定顶部那一行，其他的限制在新的高度之内。换会话、换范围或提交、打开另一个文件、换根目录时照旧回到开头。
- [x] **D4 点窗格里的按钮不算选中这个窗格**（复现）— 当前窗格是聊天时，在 Changes 的文件列表里点一个文件，再按 `PageDown`，差异不动。C8 改成只认当前窗格后，这个问题才显现出来。在窗格的任何位置按下鼠标，包括里面的按钮、列表行、滚动条，都让它成为当前窗格；被菜单、弹窗盖住的位置不算。输入框的焦点不变。
- [x] **D5 正在读的文件从列表消失时落在别的文件中间**（复现）— 读到第 4 个文件的中间，这个文件被提交或还原，屏幕直接落到第 5 个文件的第 26 行。这时把它后面第一个还在的文件放到顶部；后面没有文件时到末尾。
- [x] **D6 测试**（两个平台）
  - D1–D5 每条按上面的步骤写用例。
  - D1 另加随机测试：差异里约三分之一是空行与 `}`，每次随机增删 1–3 处，每处 1–6 行；顶部第一个内容唯一的行没有被删时，它的高度变化不超过一行（它上面那几行可见内容自己被改动时允许差几行，写清楚判断条件）。`Unified` 与 `Split` 各 500 次。
  - 5 万行全部换行的差异更新一次，记录用时，写进报告。

#### S7 第二次收尾

文件：`odin/src/ui/board_changes.odin`；测试加在 `odin/src/s7c_test.odin`

S7 收尾审查：D1–D6 用原来的步骤重跑都已修好，196 张截图没有变化。给每一行编号后随机增删 600 次：顶部那一行还在时，593 次全部对应正确。还剩两处，只修这两处。不改协议、插件、C ABI、宿主与文字，截图不应变化。

- [x] **E1 看着文件列表时，列表变化会让页面跳走**（复现，D5 带入一部分）— 未提交范围有 60 个文件，滚到列表中间（500），第一个文件被提交，页面直接跳到差异区（500 → 1543）。在末尾多一个文件，列表上移一行；在开头多一个文件，列表错开两行多（500 → 592）。原因是顶部还在文件列表里时，也拿第一段差异来固定位置。
  - 顶部在文件列表里时，固定的是列表里的那一行（文件或新文件夹，按路径认）：它上面增减几行，滚动就跟着移动几行；下面的增减与各段差异的变化都不影响它。
  - 这一行自己消失时，用它后面第一个还在的行；后面没有时留在列表末尾，不进入差异区。
  - 顶部在列表上方的提示条或按钮上时，滚动位置不变。顶部已经进入某一段差异时，D1、D5 的行为不变。
- [x] **E2 正在读的重复行被删时会跳到别处**（复现）— 顶部那一行是空行或 `}`，它被删掉后，会对应到文件里另一处内容相同、但前后都不同的行，最多差 25 行；7 次里错了 6 次。
  - 一行在新旧两份的中间部分里不是唯一的，并且前后相邻的行一行都对不上时，当作没有找到，接着找它后面的一行。这条规则对后面的每一行同样适用。
- [x] **E3 测试**（两个平台）
  - E1：上面三种情况，加上列表中间的行消失、新文件夹行、切换标签再回来时列表有变化，核对顶部那一行的路径与高度。
  - E2：D6 的随机测试改成给每一行编号。顶部那一行还在时对应到它自己；被删时对应到它后面第一个还在的行，或者内容相同且前后至少有一行相同的行。唯一的例外是重复的行前后两侧都刚好被改过，这时可以用它后面最近的、能确认的一行；测试里要判断出这种情况并统计次数，不能用它掩盖别的错误。`Unified` 与 `Split` 各 500 次。

### MVP 验收（M3）

S4–S7 与 SD 全部合并后，在 macOS 与 Windows 真机上各完成一次连续 30 分钟的真实开发会话：多行中英文输入、阅读含代码的回复、复制代码、查看文件与 Diff、切换模型、回答一次提问。除终端与 D2 列出的审批类型外，不需要切回经典模式。同时按[附录 D](#附录-d画板与代码对照) 复查一遍 MVP 范围内的画板。

---

## 9. SD：设计对齐

**目标**：外壳、标签条、侧栏与快捷键和最新设计稿一致，两个平台都对齐。MVP 验收前必须完成。

2026-12-25 按 `51a3177` 重新核对过一遍。S2–S7 期间已经对齐的有：`+` 菜单里假的 `Things here` 二级菜单已删除，`menu_format_shortcut` 的修饰键顺序已正确，`Preferences` 里已有主题卡片、语言与完整调色板。下表是还没对齐的部分。

| 位置 | 设计稿 | 现有代码 | 轮次 |
| :--- | :--- | :--- | :---: |
| Windows 标题栏高 | `48` | 收到安全区前按 `38`；宿主的兜底值是 `52`（`OdinLayer.cs:258`、`:361`） | A |
| Windows 右侧让位 | 三键 `138` 加间隔 `8` | 收到安全区前只留 `138`；全屏没有三键时仍留 `138` | A |
| 标题栏右侧 | `重制 / 经典`，然后是账户（头像加名字） | 多出 `+`、插件、主题三个按钮；账户在切换控件左边，只有图标 | A |
| 页面标题 | `Inbox` 是加粗文字加一句灰色说明，不是标签 | 画成标签（`titlebar_build`） | A |
| 标签 | 宽 `64–192`、间距 `1`、选中的标签与窗格连成一体；`+` 按钮 `26` | 宽 `40–180`、间距 `3`、有描边；`+` 按钮 `22` | A |
| 窗格 | 没有描边 | 有描边，当前窗格是强调色描边 | A |
| `+` 菜单 | 宽 `200`、没有搜索框，只列还没打开的视图 | 有搜索框，已打开的也列出 | A |
| 侧栏 | 宽 `252`；顶排只用来拖动窗口；`New`、`Search` 两个整行；行高 `32` | 宽 `240`；顶排放了名称、搜索与 Inbox 图标；没有 `Search` 行；行高 `28–30` | A |
| 会话行 | 行首没有圆点，状态点在行尾代替时间 | 行首一直有圆点，空闲也画绿点 | A |
| 侧栏底栏 | Home（彩色标志）、折叠、Inbox、Things、Settings | 缺 Inbox，标志是单色 | A |
| 收起后的侧栏 | 上：New、Search；下：Inbox、Settings、展开、Home | 上：Search、Inbox、New；标题栏还多一个展开按钮 | A |
| 收起后首个标签 | macOS 右移 `28`，Windows 不右移 | macOS 右移 `30`；两端都被展开按钮再推开 | A |
| L1 上的次级文字 | `design-system.md` §7.3 的加强色 | 与窗格内用同一个灰 | A |
| 快捷键写法 | Windows 用 `Ctrl+Shift+F`、`Ctrl+Alt+Q`、`Enter`、`Backspace` | 两份格式化函数：`widgets.odin:447` 的顺序与键名都不对，`menu.odin:1239` 不换键名 | B |
| 快捷键动作 | 见 SD-B 的表 | 大多没有；`⌘K`、`⌘N`、`⌘B`、`⌘,` 不检查 `Alt` 与 `Shift` | B |
| Windows 切换键 | `F5`、`Ctrl+Alt+G` | 只有 `F5` | B |
| 主题与背板的位置 | `Your Settings → Preferences` | `Settings` 里还有一个 `Appearance` 分区 | B |
| 分屏方向 | 右、下、左、上 | 只有左右两组，`Split Right` 打开的是 `Session Info` | C |
| Windows 界面字体 | Segoe UI Variable Text，其次 Segoe UI | 只加载 `segoeui.ttf` | C |
| Inbox 左栏宽 | `452` | `min(390, 28%)` | C |
| 账户与设置弹窗 | `1000 × 676`，导航 `212` | 账户 `980 × 650`、`210`；设置的导航 `216` | C |
| 弹窗内部 | 导航项高 `28`、无间距，分组标题高 `32`；正文分组标题离卡片 `6` | 导航项间隔 `2`、标题 `22`，越往下偏得越多；正文第一组高了 `8` | D |
| Plugins 页 | 内容宽 `680`，标题左侧有图标块 | 宽 `840`，没有图标块 | D |
| Home 页 | 标志 `72` 加衬线字标 `ROAM`，两栏 `446` 与 `424`、间距 `44` | 标志 `68` 加普通字体 `R O A M`，两栏间距 `36`，位置低 `10` 左右 | D |
| Start 页 | `Work on` 里项目名加粗、没有图标；`Show me around` 是直角 | 有文件夹图标；按钮是胶囊形 | D |
| Session Info 页签 | 与 Inbox 相同的下划线页签 | 按钮式页签 | D |
| Inbox 详情 | 内容宽 `584`，头部是图标块加两行来历 | 宽 `640`，头部是两个胶囊，来历在标题下面 | D |
| 图标 | `Terminals` 用 `square-terminal`，刷新用 `refresh-cw`，新增的文件用 `file-plus`，语言用 `languages` | `terminal`、`rotate-ccw`、`file-code`、`globe` | D |
| Inbox 图标与历史行 | 权限提升是闪电；历史行有一行原因 | 盾牌；没有原因 | E |
| Home 右栏、Session Info 内边距 | 两栏都有 `background`；内容左右 `24` | 右栏透明；左右 `16` | E |

已经一致、不用改的：Windows 三键的宽度与颜色（`PiWindow.Remastered.cs`）；等宽字体 Cascadia Mono；放不下时未选中的标签只留图标。

**有意不同的地方**

- **`+` 菜单的 `New…`、"此处的条目"与蓝点**：要等 `session.things`、`things.create` 接上（S8+），在此之前不显示。侧栏底栏的 Things 三态同理。
- **Plugins 页左上角的返回按钮**：画板没有，但它是这一页唯一看得见的出口，保留。
- **macOS 真机的标题栏**：官方原生工具栏会占用标题栏一段宽度，安全区以宿主上报为准，画板的 `38` 是没有工具栏时的高度。
- **字号**：画布的界面字号比程序内大 `2 px`，不算差异，本迭代不改字阶。
- **`Shortcuts` 页没有搜索框**：重制版只有十几个快捷键，一屏放得下。自定义与重置走经典模式。
- **`移动到` 里没有 `Another session`**：重制版还不能把视图开到另一个会话里，先只列相邻的窗格组。
- **Home 的 `Global` 是列表，不是图标方格**：`home.overview` 只有名称与状态，方格要按种类配图标、点开还要有详情页，等 `session.things` 接上（S8+）再做。右栏是已配置的提供方，画板的登录列表要接登录流程，仍走经典模式。
- **Session Info 的 `Trace` 是列表，不是时间轴**：协议里没有每一步的开始时间，不能推算。`Context`、`Data` 两个页签与对话选择器同样没有数据。
- **Plugins 没有丢弃、重启、添加与更新**：没有后端，走经典模式，所以标题右侧保留 `Open in Classic`。
- **Preferences 的文字大小、详细程度、起始应用不显示**：没有后端。多出来的背板材质与 43 套调色板保留。

### SD-A：外壳、标签条与侧栏

文件：`odin/src/ui/titlebar.odin`、`shell.odin`、`panes.odin`、`menu.odin`、`widgets.odin`、`theme.odin`、`icons.odin`、`hosts/windows/OdinLayer.cs`、`odin/tools/visual_review/main.odin`。对照画板：`Main`、`CodingCompact`、`CodingAddView`、`Rail`、`RailCompact`、`WindowActions`、`Tab`、`AddViewMenu`、`Inbox`、`Start`、`Home`、`Plugins`，以及各自的 `Win*`。

这一轮不改协议、C ABI 与控制消息，不加快捷键，不动 `Appearance` 分区。下面的数字单位都是 `dp`。

- [x] **A1 标题栏高度与右侧让位**（`titlebar.odin`、`OdinLayer.cs`）
  - `titlebar_compute_height` 改为带上平台：收到的高度在 `24–80` 之间就用它；没收到，或收到 `0`（全屏）时，macOS 用 `38`、Windows 用 `48`。
  - Windows 右侧让位：没收到安全区时 `146`；收到且高度大于 `0` 时，取 `146` 与上报值中较大的一个；收到且高度为 `0` 时没有三键，不留窗控位置，和 macOS 一样只留右边距。
  - macOS 右边距 `6`，与窗格右缘齐；上报的 `inset_right` 更大时用它。
  - `OdinLayer.cs` 两处 `52.0` 改为 `48.0`。提成一个常量，`PiRemastered.Tests` 能测到就补一条。
  - 测试：两个平台各测没收到、正常、全屏三种；全屏时账户按钮的右缘贴着窗口右边距，`重制 / 经典` 仍可点。
- [x] **A2 标题栏右侧**（`titlebar_build_right_controls`）
  - 只留两样，从左到右：`重制 / 经典`、账户。删掉 `##tb_quick_menu`、`##tb_plugins_pill`、`##tb_theme_toggle`，以及不再有人用的 `Titlebar_Action` 成员、`quick_btn_rect`、无障碍节点常量与参数。对应功能仍在 `⌘K`、右键菜单与设置里，逐个确认入口还在。
  - 切换控件高 `24`、圆角 `6`、内边距 `2`，两个按钮高 `20`、左右内边距 `8`、圆角 `4`，按钮之间没有间距，外框没有描边；选中的底色是 `overlay_tint` 的 `0.14`，深浅主题都一样。
  - 账户是高 `26`、圆角 `13` 的胶囊，内边距左 `3` 右 `8`，间距 `6`：直径 `20` 的圆形头像（底色 `COLOR_PI_DOT_SKY`，字 `#071018`，内容是 `store.user_name` 的第一个字符，字母转大写），后面是名字。名字最宽 `96`，超出省略。`user_name` 为空时显示 `26` 的 `User` 图标按钮，不显示占位名字。
  - 两样之间间距 `6`，左侧留 `10`。
  - 窗口变窄时先收起名字，只留头像；`重制 / 经典` 在任何宽度下都完整可点。
  - 右侧控件的宽度用实际文字宽度算，去掉写死的 `180` 与 `106`，标签条按它让位。
- [x] **A3 标签条与窗格**（`build_pane_group_column`、`pane_pod_tab_bridge_draw`）
  - 标签高 `32`、贴底，宽 `64–192`，左内边距 `12`、右 `8`，间距 `7`，图标 `14`，标签之间 `1`。`Chat` 没有图标。选中且不是 `Chat` 的标签有 `18 × 18`、圆角 `4` 的关闭按钮。数量用 L1 三级文字色，不用强调色。
  - 图标用文字的颜色：选中是 `text_color`，未选中是 L1 次级文字色；不用强调色。
  - 选中的标签没有描边，底色与窗格相同，上方两角圆角 `6`。右下角有一个半径 `6` 的内凹圆角接到窗格上；左下角同样有，除非标签左缘与窗格左缘对齐，这时改为把窗格左上角画成直角。内凹圆角可以用 `dl_push_arc_ring` 加 `6 × 6` 的裁剪来画。
  - 窗格左上角只在"选中的标签与窗格左缘对齐"时是直角，其余情况是圆角 `6`。单窗格页面（Inbox、Start、Plugins、经典模式卡片）四角都是圆角 `6`。
  - 去掉窗格的描边，包括当前窗格的强调色描边。`##content_pod` 与 Inbox 的两块同样处理。
  - `+` 按钮 `26 × 26`、圆角 `6`、图标 `16`，离末标签 `2`，底边距标题栏底 `3`。
  - 放不下时按这个顺序收缩：先收账户名字；再把未选中的非 `Chat` 标签收成只有图标；仍放不下再压缩选中标签的文字。`+` 与关闭按钮任何时候都不变窄。去掉按标签个数写死的 `crowded` 一类分支，改为按实际宽度判断。
  - 窄窗口的规则不变：macOS 原生工具栏让标签放不下时，标签移到第二行（`tabs_on_row2`）。
- [x] **A4 `+` 菜单**（`menu_open_add_view`、`populate_submenu_items`）
  - 宽 `200`，没有搜索框，只有一层。
  - 只列**还没打开**的视图，任意一组里打开了都算；顺序为 `Files`、`Terminals`、`Changes`、`Session Settings`、`Session Info`。右键菜单里的 `Add a view` 子菜单用同一份列表。
  - 五个都打开时不显示 `+`，右键菜单也不显示这一项。上游同样如此（`hasAddChoices`）。
  - 从哪一组的 `+` 打开，就放进哪一组（上游 `onAdd(pick, group)`）；从右键菜单打开时放进当前组。现在一律放进右组。
  - 测试：每个列出的项都能打开对应视图，且打开后从菜单里消失，关闭后重新出现。
- [x] **A5 收起后的首个标签**
  - 去掉 `##tb_rail_toggle` 的两处（标签条与 `titlebar_build`）。展开只靠侧栏底部的按钮与 `⌘B`。
  - macOS 没有收到安全区时左侧让位由 `78` 改为 `76`，收起后（侧栏 `48`）首个标签正好右移 `28`；收到时照旧用上报值。Windows 不右移，标签贴住窗格左缘。
- [x] **A6 侧栏展开态**（`build_sidebar_rail`、`ui_session_row`）
  - 默认宽 `252`，仍可在 `180–360` 之间拖动。
  - 顶排与标题栏等高，留空，整块可拖动窗口。删掉 `emit_rail_header_items` 与 `use_second_row`。
  - 下面是一个滚动区，内边距上下 `4`、左右 `8`，行与行之间没有间距，所有行高 `32`、圆角 `6`、左右内边距 `8`、图标 `16`、间距 `8`，悬停底色 `0.06`、选中 `0.12`。
  - 依次为：`New` 整行（行尾不标快捷键，在新建页时选中）；`Search` 整行，行尾标 `⌘K`（Windows 为 `Ctrl+K`），是普通小字，不是按键框；`Pinned`、`Projects`、`Sessions` 三组；`Archive`（上方空 `8`，行尾箭头 `14`）。`New`、`Search` 随列表一起滚动，与稿子一致。
  - 分组标题内边距 `12 8 4`。文字用 L1 三级文字色。
  - 项目行只有文件夹图标与名称，去掉行首箭头；点击仍然折叠或展开，图标在打开与合上之间切换，无障碍节点要有展开状态。项目下的会话左内边距 `32`。
  - 会话行：去掉行首圆点与置顶图标。行尾平时显示时间；运行中显示强调色圆点，失败红点，已停止黄点，有未读强调色圆点，显示圆点时不显示时间；圆点直径 `7`、左右各空 `3`。空闲且已读时没有圆点。悬停时换成 `⋯`。圆点是静态的，不为它请求帧。
  - 空列表的提示改为引用 `New` 这一行，不再写"点击 +"。
- [x] **A7 侧栏底栏与收起态**
  - 展开时底栏高 `44`，内边距左右 `8`、下 `6`，间距 `2`，按钮 `28`、圆角 `6`、图标 `16`。顺序为 Home（`18` 的彩色标志，复用 `Pi_Logo_Draw`）、收起、弹性空白、Inbox、Settings。
  - Inbox 有等待项时，右上角有直径 `6` 的强调色圆点，距右 `4`、距上 `4`；在 Inbox 页时底色 `0.12`。数量写在无障碍名称里（现有的 `rail.inbox_unread.*`）。
  - 收起时宽 `48`：顶排留空；上方是 `New`、`Search`，按钮 `32`、间距 `4`、上下内边距 `4`；底部从上到下为 Inbox、Settings、展开、Home，下内边距 `8`。中间不放内容。展开按钮用带箭头的面板图标（画板 `RailCompact` 里的 `m14 9 3 3-3 3`），`icons.odin` 没有就补上。
  - 窗口窄于 `540` 时侧栏被强制收起，这时点展开没有效果，所以不显示展开按钮，`⌘B` 也不改变保存的状态。
- [x] **A8 L1 上的文字颜色**（`theme.odin`）
  - `Theme` 增加两个派生色：L1 次级文字与 L1 三级文字。四套核心主题用 `design-system.md` §7.3 的表。其余调色板在 `background` 上求解：深色 `13.0:1` 与 `10.0:1`，浅色 `9.8:1` 与 `7.8:1`，达不到时取 `text_color`。
  - 用在侧栏、标签条、标题栏右侧控件与 Inbox 标题的说明文字，也包括只有图标的按钮。窗格、菜单与弹窗里不用。
  - 测试：43 套调色板都有值，且次级不弱于三级、三级不弱于 `text_muted_color` 在 `background` 上的对比度。
- [x] **A9 页面标题**（`titlebar_build`）
  - Inbox：左侧留 `12`，加粗的 `Inbox` 后面空 `8` 接一句 L1 三级文字色的 `inbox.subtitle`，都不是标签，也不可点；放不下时先省略说明，再省略标题。
  - Start、Home、Plugins 不显示标题；Plugins 保留返回按钮。经典模式卡片页用与 Inbox 相同的文字样式，只有标题。
- [x] **A10 截图**（`visual_review/main.odin`）
  - Windows 场景的安全区统一为高 `48`、宽 `1294`、右 `146`（窄窗口按比例换算宽度），现在有六处是 `38`、`1302`、`138`。
  - 场景的 `hello` 带上 `userName: "Ann"`，至少留一个没有 `userName` 的场景。
  - 新增场景，都以画板的 `1440 × 900` 出图：`Main`、`CodingCompact`、`Inbox`、`Menus` 与对应的 `WinMain`、`WinCodingCompact`、`WinInbox`、`WinMenus`，再加 `WinLight`。另加 `CodingAddView` 一张，以及 Windows 全屏一张。
  - 每个新场景用断言核对位置，误差不超过 `1`：标题栏高、侧栏宽、首个标签的左缘与上缘、`+` 的左缘、切换控件与账户的左右缘、底栏按钮的左缘。期望值从画板算出来写在场景旁边，注明来自哪张画板。
- [x] **A11 收尾**
  - 现有测试里断言旧布局的（例如 `engine_test.odin:865` 起的工具栏避让）改为断言新布局，不能只删断言：标签仍要避开 `329` 宽的原生工具栏，标题栏控件仍然互不重叠，`480` 宽时 `Chat` 仍在第二行。
  - `honesty_test` 的点击遍历覆盖新的侧栏行、底栏按钮与账户按钮，每个都要有效果。
  - 展开、收起、窄窗口三种布局下空闲时不请求帧。
  - 删掉不再引用的 i18n 键之前，先确认 `docs/i18n-tokens.json` 的键没有别处在用；画板里有、只是还没接数据的键保留。
  - `docs/architecture.md`、`README.md` 里提到标题栏按钮的地方同步修改。

### SD-B：快捷键与外观设置

文件：`odin/src/ui/shell.odin`、`panes.odin`、`titlebar.odin`、`widgets.odin`、`menu.odin`、`icons.odin`、`board_settings.odin`、`odin/src/subscriptions.odin`、`plugin/web.tsx`、`plugin/test/bridge.test.tsx`、`docs/i18n-tokens.json`、`odin/tools/visual_review/main.odin`。对照画板：`AccountKeys`、`AccountPreferences`、`AccountNav`、`SettingsNav`、`ContextMenu`、`Rail`、`Menus`，以及各自的 `Win*`。

这一轮不改协议、C ABI、控制消息与宿主代码。先做 B1–B5（SD-A 审查发现的问题），再做 B6–B11。

**先修**

- [x] **B1 `Archive` 是空壳**（读代码发现，违反硬性规则第 2 条）
  - 现象：点 `##rail_archive` 只翻转箭头，`archive_expanded` 没有别的用处。插件早就在 `sessions.list` 里发了 `archived: true` 的会话，Odin 端把它们全部跳过。
  - 展开后在它下面列出 `archived` 的会话，顺序沿用插件给的（`updatedAt` 是归档时间，新的在前）。行高 `32`，左内边距 `32`，名称用 L1 次级文字色，行尾是归档时间；悬停时行尾换成恢复图标。
  - 点击一行等于"恢复并打开"，与上游 `ArchivedItem` 一致：发现有的 `sessions.archive`（`archived: false`），**收到成功回复后**才跳到该会话；失败时用现有的错误提示，行留在原处；等待回复期间这一行不可再点。无障碍名称写明是恢复并打开。
  - 这些行没有右键菜单和 `⋯`，置顶、重命名对归档会话无效。
  - 没有归档会话时显示一行"没有已归档的会话。"。插件只读上游的第一页，也不列归档的项目，所以展开后末尾固定有一行"在经典模式查看全部"，切到经典模式的当前页面。
  - 测试：展开后列出的就是归档行；点击只发一条 `sessions.archive`，回复前不跳转，成功后跳转，失败后不跳转；`honesty_test` 里"只断言标志翻转"的那条改成断言看得见的行。
- [x] **B2 窄窗口里标签条放不下**（复现）
  - 复现：默认三个右侧标签、侧栏展开，Windows 窗口宽 `880–1120` 时，右组选中标签的关闭按钮被裁掉或画到标签外面；`680–760` 与 `480–520` 时 `+` 盖在 `重制 / 经典` 上。macOS 在 `560–640` 有同样的问题。macOS 有 `329` 宽原生工具栏、窗口宽 `480`、英文界面时，账户按钮超出窗口右缘 `19`。
  - 原因：`active_min_w` 会压到 `36`，而非 `Chat` 标签光图标、关闭按钮与内边距就要 `59`；再放不下时也没有后备办法。
  - 选中标签的最小宽按内容算：`Chat` 为 `64`；其余为左右内边距加图标、数量（有才算）、关闭按钮与它们之间的间距。文字剩下的宽度放不下一个字时不画文字。
  - 收缩顺序改为：账户名字 → 未选中的标签只留图标 → 压缩选中标签 → `重制 / 经典` 只留可点的 `经典` 一个按钮 → 标签区横向滚动。滚动用现有的 `.Scroll_X`，与上游 `tab-bar` 一致：选中的标签始终完整可见，`+` 在滚动区外面，紧跟在后。`titlebar_build` 用同一个"只留 `经典`"的规则。
  - 左右两组的宽度各有下限：左组 `280`；右组取 `300` 与"右侧让位 + 只留 `经典` 时的右侧控件 + `124`"中较大的一个。拖动分隔条与绘制都按这两个下限收紧，**不改写**保存的比例，窗口变宽后恢复原样。
  - 两组并排的条件由固定的 `860` 改为：窗口宽不小于 `860`，且放得下侧栏、边距与两组的下限。绘制、订阅、选区、差异等所有调用 `panes_visible` 的地方用同一个结果，不能各算各的。
  - 侧栏强制收起的条件由固定的 `540` 改为：窗口窄于 `540`，或展开后标签区剩不到 `124`。`⌘B`、菜单、命令面板与底栏按钮共用这一个判断。
  - 测试：宽 `480–1200`、步长 `40`，两个平台 × 中英文 × 侧栏展开与收起 × 默认标签与五个视图全开，另加 macOS 的 `329` 原生工具栏。每个组合都断言：关闭按钮在标签内且没有被裁；`+` 完整且不与右侧控件重叠；选中的标签可见；右侧控件不出界、不伸进原生工具栏。复用同一个视图改尺寸，整条测试控制在几秒内。
- [x] **B3 设置与账户弹窗超出窄窗口**（读代码发现）
  - `board_settings.odin:44` 与 `:531` 的最小宽 `640`、`620` 和最小高 `420` 大于窗口下限 `480 × 360`，关闭按钮会落到窗外。
  - 宽高都不超过窗口减 `24`。窄于 `620` 时左侧导航收成只有图标的一列，正文仍可滚动。
  - 测试：`480 × 360` 时关闭按钮、每个导航项都在窗口内且可点。
- [x] **B4 macOS 右侧让位漏掉了原生工具栏右端的按钮**（读代码发现）
  - 官方工具栏右端有 Downloads 按钮时，标题栏安全区在它之前结束（`SafeAreas.swift`、`ToolbarControl.swift`），`inset_right` 仍是 `0`。`titlebar_compute_windows_right_inset` 的 macOS 分支只看 `inset_right`，账户按钮会被它压住。
  - 收到安全区且标题栏宽大于 `0` 时，再取 `窗口宽 − (x + w)`，与 `6`、`inset_right` 比较后用最大的。函数两个平台都用，改名为 `titlebar_compute_right_inset`。
- [x] **B5 小项**
  - `Icon_Kind.Settings` 现在画成圆加八条短线，和 `Sun` 分不出来。改成画板用的齿轮轮廓（`Rail.dc.html` 里 `M12.22 2h…` 那条路径加半径 `3` 的圆），`14–18` 大小时轮廓清楚。
  - `rail_l1_icon_btn` 把"当前页"写成了 `aria.expanded`。New、Inbox、Settings 改用选中状态，与 Home 按钮一致。
  - 收起侧栏的菜单项与命令面板项：文字随状态变为"收起"或"展开"（命令面板现在一直是"隐藏侧边栏"）；侧栏被强制收起时两处都不显示，因为点了没有效果。
  - 删掉与 `panes_has_addable_views` 重复的 `menu_has_addable_views`。

**快捷键**

- [x] **B6 一张快捷键表**（新文件 `odin/src/ui/shortcuts.odin`）
  - 每一项写明：命令、文字键、分组、两个平台各自的修饰键、按键，以及可选的第二个键。`shell_handle_key` 用它判断按键，菜单、命令面板、侧栏与 `Shortcuts` 页用它取标注，不再各写各的字符串。
  - 只留一份格式化函数，`format_shortcut` 与 `menu_format_shortcut` 都删掉。macOS 按 `⌃⌥⇧⌘` 排列，键名沿用画板与现有写法（`⌥Enter`、`⌃Tab`、`⌫`、`Esc`）；Windows 按 `Ctrl+Alt+Shift+键` 排列，键名用 `Enter`、`Backspace`、`Tab`。两步键写作 `⌘; Z` 与 `Ctrl+; Z`。平台未知时按编译目标判断。
  - 修饰键精确匹配：macOS 只认 `⌘`，Windows 只认 `Ctrl`，其余修饰键必须完全相符。`⌃K`、`⌃N`、`⌃B` 在 macOS 上属于文本编辑，现在会被当成 `⌘K`、`⌘N`、`⌘B`。`F5` 也要求没有修饰键。Inbox 的 `J`、`K` 要求没有任何修饰键。
  - `Key_Id` 补上 `F`、`G`、`I`、`M`、`W`、`Semicolon`、`Backslash`，两个平台的键码都写。
  - 测试：表里每一项在两个平台上，写出来的标注与真正触发的按键一致；多一个或少一个修饰键都不触发；`AltGr`（`Ctrl+Alt`）不触发只写了 `Ctrl` 的项。
- [x] **B7 补齐动作**

  | 命令 | macOS | Windows | 动作 |
  | :--- | :--- | :--- | :--- |
  | 切换会话 | `⌘J` | `Ctrl+J` | 打开命令面板的 `Switch_Session` 页 |
  | 切换模型 | `⇧⌘M` | `Ctrl+Shift+M` | 打开命令面板的 `Change_Model` 页；条件与命令面板里 `Change model…` 是否出现相同，不满足时不处理 |
  | 打开 Inbox | `⇧⌘I` | `Ctrl+Shift+I` | 与侧栏的 Inbox 按钮相同，先关掉菜单与命令面板 |
  | 放大窗格 | `⌘;` 然后 `Z` | `Ctrl+;` 然后 `Z` | 与右键菜单的同名项相同 |
  | 关闭窗格 | `⌘W` | `Ctrl+W` | 关掉当前组的当前标签 |
  | 下一个标签 | `⌃Tab` | `Ctrl+Tab` | 当前组里循环；合并成一条标签时按显示的顺序循环全部标签 |

  - 后三个只在 Coding 页、没有任何弹层时生效。
  - 上游的"关闭窗格"指关掉当前这一个标签，不是整组。右键菜单的 `Close the pane` 现在会清空整个右组，改成与 `⌘W` 相同。当前标签是 `Chat` 时不能关：菜单项不显示，按键不处理。macOS 上没处理的 `⌘W` 由系统关闭窗口，这是现在的行为，不改。
  - 两步键：按下 `⌘;` 后记住状态，下一个键是 `Z`（不带修饰键）就执行；是别的键就清除状态并照常处理那个键；`Esc` 只清除状态。鼠标按下、窗口失焦、路由变化也清除。第二个键被用掉后，宿主可能还会送来同一个字母的文字输入，不能进输入框。
  - 菜单、命令面板恢复这些命令的标注。`Search messages…`（`⇧⌘F`）与 `Comment on line…`（`⌘/`）还没有功能，不标。
  - 测试：每个动作都从 `pi_odin_view_key` 走一遍；正在用输入法组字时不误触发；`⌘;` 后按 `Z` 时输入框内容不变。
- [x] **B8 `Ctrl+Alt+G`**
  - 重制版：Windows 上由 `shell_handle_key` 处理，与 `F5` 走同一条 `toggle` 消息，位置也与 `F5` 相同（弹层打开时照样能切）。宿主已经用 `StripAltGrModifiers` 去掉 `AltGr`，不改宿主，也不加第二个 `KeyboardAccelerator`：它分不出 `AltGr+G`，匈牙利语等键盘会打不出 `]`。
  - 经典模式：`plugin/web.tsx` 现有的 `keydown` 监听增加一种情况，仅限 Windows 宿主：`Ctrl` 与 `Alt` 按下、`Shift` 与 `Meta` 没按、`event.code` 是 `KeyG`，且 `getModifierState("AltGraph")` 为假。不写进 `ToggleEngine.keys`，上游的匹配分不出 `AltGr`。
  - 测试：`bridge.test.tsx` 用 Windows 宿主测 `Ctrl+Alt+G` 发出一次 `toggle` 并阻止默认行为；带 `AltGraph`、多按 `Shift`、macOS 宿主、长按重复时都不发。Odin 端测同样的正反情况。

**设置**

- [x] **B9 `Shortcuts` 页**（`board_settings.odin`，对照 `AccountKeys`）
  - 按 Coding、Panes、Window 分组，内容取自 B6 的表，再加上由别处处理的几个键：停止运行 `Esc`、引用回复、`Follow up` 发送、Inbox 的 `J` 与 `K`。只列真正能用的。
  - `重制 / 经典` 一行显示两个键：`F5` 与 `⌥⌘G`（Windows 为 `Ctrl+Alt+G`）。两步键画成两个键帽。
  - 末尾一行说明自定义与重置在经典模式，并带"在经典模式中打开"按钮，跳到同一页面。
  - 不做搜索框：重制版一共十几项，一屏放得下。Canvas、引导两组等对应功能接上后再加，届时一并补搜索。写进"有意不同的地方"。
- [x] **B10 外观设置合并**
  - 删除 `Settings_Section.Appearance` 与它的表单，`Settings` 默认停在 `Model Providers`。背板材质移到 `Preferences` 的主题卡片下面，选项与现在一样按平台过滤，不删减。
  - `Settings` 左下角的按钮文字改为 `Your Settings`（`settings.nav.your_settings`），打开后停在 `Preferences`。账户弹窗初始停在 `Preferences`，之后记住上次的分区。
  - 现有测试与截图里用到 `.Appearance` 的地方改到 `Preferences`，断言不能减少：背板切换仍发一次 `backdrop` 消息，43 套调色板仍可选。
- [x] **B11 收尾**
  - 新增截图（中英文各一张）：侧栏展开归档；Windows `1000 × 800`、侧栏展开、两组并排；Windows `480 × 600`；macOS `480 × 600` 带 `329` 原生工具栏；`Shortcuts` 页 macOS 与 Windows 各一；`Preferences` 页（看得到背板材质）；带快捷键标注的右键菜单 macOS 与 Windows 各一；`480 × 360` 的设置弹窗。
  - 文档同步：`README.md`、`docs/architecture.md`（`:121–122` 一带）、`docs/design-system.md` 的快捷键表。删掉不再使用的 i18n 键之前确认别处没有引用。
  - `Shell` 不新增跨帧字符串泄漏；空闲时不请求帧，包括按下 `⌘;` 等第二个键的时候。

| 命令 | macOS | Windows | 归属 |
| :--- | :--- | :--- | :---: |
| 向右、向下分屏 | `⌘\`、`⇧⌘\` | `Ctrl+\`、`Ctrl+Shift+\` | SD-C |
| 向左、向上分屏 | `⌥⌘←`、`⌥⌘↑` | `Ctrl+Alt+←`、`Ctrl+Alt+↑` | SD-C |
| 引用回复 | `⌥⌘Q` | `Ctrl+Alt+Q` | S5 已完成 |
| 搜索消息 | `⇧⌘F` | `Ctrl+Shift+F` | S8+，随 `⌘K` 真检索 |
| 评论某行 | `⌘/` | `Ctrl+/` | S8+，随评审评论 |

> 经典模式的默认键位不同：分屏、放大、关闭与换标签都在 `⌘;`（`Ctrl+;`）之后按第二个键，侧栏没有默认键位。`⌘W`、`⌃Tab` 这类直达键只在重制版生效，不去改经典模式。

### SD-C：四向分屏、Windows 字体与逐张对照

文件：`odin/src/ui/panes.odin`、`shell.odin`、`shortcuts.odin`、`menu.odin`、`titlebar.odin`、`selection.odin`、`virtual_lines.odin`、`board_chat.odin`、`board_changes.odin`、`board_review.odin`、`board_collab.odin`、`board_settings.odin`、`board_inbox.odin`、`odin/src/subscriptions.odin`、`odin/src/engine.odin`、`odin/src/proto/stream.odin`、`odin/src/gpu/font*.odin`、`odin/tools/pane_cases/`、`odin/tools/visual_review/main.odin`、`odin/build.ps1`、`scripts/`、`.github/workflows/ci.yml`、`docs/`。对照画板：`ContextMenu`、`AccountKeys`、`AccountPreferences`、`AccountNav`、`SettingsNav`、`Settings`、`Inbox`、`InboxList`、`Main`，以及各自的 `Win*`。

这一轮不改协议、C ABI、控制消息、宿主与插件代码。先做 C1–C4（SD-B 审查与 CI 发现的问题），再做 C5–C12。

**先修**

- [x] **C1 Windows CI 有 5 个 Odin 测试失败**（`5de8950` 的 CI，已在 macOS 上原样复现）
  - 4 个是测试把修饰键写死成 `modifiers = 8`（`⌘`），按键又取自默认平台，在 Windows 上变成 `Win+,`：`engine_test.odin` 的 `test_d5_global_and_session_settings_targets`、`test_d8_d9_d10_…`、`test_e2_user_input_never_disappears`、`test_j3_window_refocus_…`。改成从 `ui.shortcut_binding_for(平台, 命令)` 取。其他测试里凡是没有先发 `host` 消息又写死修饰键的，一并改。
  - 第 5 个是 `test_l1_virtualized_512kb_…`：Windows 默认给三键留 `146`，`880` 宽时只放得下一组窗格，显示的是 `Chat` 而不是 `Files`。测试里先让右侧组成为当前组，断言不变。
  - 让这类问题在本机就能发现：默认平台现在分散在五处 `ODIN_OS` 判断里（`proto/stream.odin` 的 `store_init`、`shell.odin` 的初始背板与文本编辑键、`shortcuts.odin` 两处、`titlebar.odin`）。收成 `proto` 里的一个函数，并接受编译开关 `-define:PI_ODIN_DEFAULT_PLATFORM=windows|macos`，不给就按编译目标。`odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1 -define:PI_ODIN_DEFAULT_PLATFORM=windows` 在 macOS 上必须全绿。
  - 新增 `scripts/check-windows-target.sh`：在临时目录搭一个 `ODIN_ROOT`，其余内容用符号链接指回真正的 Odin，只给 `vendor/stb`、`vendor/wgpu` 补上空的 `.lib` 占位文件，然后运行 `odin check odin/src -no-entry-point -target:windows_amd64`。不改 Homebrew 目录。C10 的 Windows 专用代码靠它在 macOS 上做类型检查。
  - 两条命令写进本文件的"统一验证命令"和 `AGENTS.md`。
- [x] **C2 标签条滚不动**（复现）
  - 复现：Windows `480` 宽，标签区只有 `161`，右端的 `Terminals` 被裁掉一截。连续滚动八次，偏移一直是 `0`。
  - 原因：`shell_sync_pane_tab_scroll` 每一帧都把选中的标签拉回可见范围。这是 B2 的要求写错了：上游只在选中项变化时才滚过去。
  - 改为只在选中的标签、标签集合或可用宽度变化时滚入可见范围，其余时候由用户自己滚。标签条只能横滚，竖向滚轮也当作横滚；这条只对标签条生效，不影响对话里的表格与代码块。
  - 测试：滚动后停在原处；切换标签、改变窗口宽度后重新完整可见；滚动停下后不请求帧。
- [x] **C3 右键菜单作用在错误的窗格上**（复现）
  - 复现：当前组是左侧的 `Chat`，在右侧窗格里点右键，菜单里没有"关闭窗格"，"放大窗格"放大的是左侧。原因是指针事件只在左键时更新当前组。
  - 右键与左键一样，先把所在的组设为当前组；点在标签上时先切到那个标签，再打开菜单。右键不改变输入焦点。合并成一条标签的窄窗口同样适用。
- [x] **C4 小项**
  - `Shortcuts` 页的 `⌥Enter` 一行只写着"排队"，看不出是什么动作。新增文字键，写作 `Send as a follow-up`、"排队发送"。
  - 关掉选中的标签后，接着显示它**后面**的那个，没有才显示前面的，与上游一致；现在显示的是前面的。
  - `⌘B` 在侧栏被强制收起时仍要吃掉这个键，现在交还给了系统。

**四向分屏**

- [x] **C5 窗格树**（`panes.odin`）
  - 照上游 `plugins/layout/tree.ts` 的结构做：节点是横排或竖排的切分，带两个或更多子节点与各自的份额；叶子是一组标签。整理规则也相同：空组去掉，份额给前一个邻居（没有才给后一个）；只剩一个子节点的切分由子节点代替；方向相同的切分并进父节点。
  - 组数上限取 `6`，即 `Chat` 加五个可选视图，所以实际上没有限制。用固定大小的数组，不为节点单独分配内存。
  - 操作：把当前标签分到某一侧（只有一个标签的组不能分）、把当前标签移到某一侧的相邻组、关闭、打开、切换、拖动分隔条。相邻组的判断照上游 `neighbourOf`。打开视图时没有指定组，就照上游 `openPane`：放进第一个不含 `Chat` 的组，没有这样的组就在 `Chat` 右侧新开一组。`+` 仍加到它所在的组。
  - `Chat` 在任何组里都不能关，现在只有左侧组有这条限制。
  - 组的槽位编号会用在盒子的 ID 与行缓存里，换了槽位，滚动位置就丢了。所以分屏与移动时，**正在看的那个视图留在原来的槽位**，换槽位的是其余的标签。
  - `panes_split_right` 不再打开 `Session Info`。`split_count` 与固定的 `groups[2]` 去掉，长度为 `2` 的数组（`virtual_file`、`virtual_prompt`、`pod_bridge_draws`、`pane_pod_boxes` 等）与 `slot = pane_idx == 1 ? 1 : 0` 这类写法一并改掉。
  - 对照用例：新增 `odin/tools/pane_cases/gen.mjs`，用 Node 直接加载上游的 `tree.ts`（只读，不复制进仓库），以固定种子生成几百段随机操作，记录每一步之后的树形、份额、各组标签、选中项与焦点，存成 `plugin/test/fixtures/panes.cases.json`，Odin 逐步比较。文件控制在 `300 KB` 以内。
  - 不变量测试：同样的随机操作里，每个视图最多出现一次，`Chat` 恰好一次，没有空组，每个槽位最多被引用一次，当前组有效，零泄漏。
- [x] **C6 布局与绘制**（`shell.odin`）
  - 由一个函数算出各组与分隔条的矩形，绘制、`Composer` 宽度、`Changes` 与 `Files` 的可用宽高、指针命中都用它，不再各自估算。
  - 组间距 `6`。贴着窗口顶边的组，标签条在标题栏里；其余的组，标签条高 `32`，画在窗格上方，不是标题栏的拖动区。
  - macOS 的左侧让位只给左上角的组，右侧控件与让位只给右上角的组；同一组可以两样都有。标题栏与内容区的无障碍地标各只有一个。
  - 每组的最小宽为 `280`；右上角的组沿用 B2 的规则，左上角的组沿用 B2 的左侧规则。最小高为标签条加 `120`。嵌套的切分逐层累加。
  - 放不下时与现在一样：只显示当前组，标签条合并列出全部标签，顺序按树的先后。含左右切分时仍要求窗口宽不小于 `860`。放得下以后恢复原样，保存的份额不改写。
  - 每个切分的分隔条都能拖，只影响两侧相邻的部分，按最小尺寸收紧；左右切分用左右光标，上下切分用上下光标。去掉 `0.28–0.72` 的固定范围。
  - 订阅、选区、输入焦点、`changes_handle_scroll_key` 等所有问"谁可见"的地方，用同一个结果。
- [x] **C7 菜单与快捷键**

  | 命令 | macOS | Windows |
  | :--- | :--- | :--- |
  | 向右分屏 | `⌘\` | `Ctrl+\` |
  | 向下分屏 | `⇧⌘\` | `Ctrl+Shift+\` |
  | 向左分屏 | `⌥⌘←` | `Ctrl+Alt+←` |
  | 向上分屏 | `⌥⌘↑` | `Ctrl+Alt+↑` |

  - 加进 B6 的表，`Panes` 分组。生效条件与 `⌘W` 相同，要排在文本编辑键之前。Coding 页没有弹层时，不能分也要吃掉这个键，不发出提示音。
  - `拆分窗格` 子菜单依次是右、下、左、上、分隔线、放大、关闭，图标与标注照 `ContextMenu`。不能分的情况：这一组只有一个标签、分完放不下、窗口窄得只显示一组。不能分时四项灰显，用现有的 `disabled` 样式，不响应点击。放大状态下可以分，分完退出放大。
  - 新增 `移动到` 子菜单：列出确实存在的相邻组，文字用 `menu.move.group_left`、`group_right`，另加上方、下方两个键。没有相邻组时整项不显示。画板里的 `Another session` 要等跨会话打开视图，先不做，写进"有意不同的地方"。
  - 右键菜单中段的顺序按画板调整：拆分窗格、切换主题、移动到，然后是系统背板、添加视图。菜单最小宽由 `216` 改为 `188`，内容更宽时照常撑开。
  - 命令面板加入"向右拆分窗格""向下拆分窗格"（`menu.split_right_full`、`split_down_full`），不能分时不出现。`Shortcuts` 页四个方向都列，左、上两个补上同样格式的文字键。

**对照画板**

- [x] **C8 设置与账户弹窗**
  - 两个弹窗最大都是 `1000 × 676`，左侧导航宽 `212`。账户弹窗现在是 `980 × 650` 与 `210`，设置的导航是 `216`。标题区高、正文内边距按画板核对。
  - 账户导航的顶部：有名字时显示头像首字母（颜色与标题栏的头像相同，直径 `32`）和名字，没有名字时才用现在的图标加"你"。导航项按"你""你的偏好设置""登录与安全"分三组。`Sign in another device` 与 `Sign out` 还没有功能，不显示。
  - `Shortcuts` 页的行高由 `26` 改为 `40`，内边距 `7 × 12`，键帽高 `20`。一屏放不下就滚动。
  - `Preferences` 的主题卡片照画板重画：上面是高 `64` 的色块，里面三条线表示文字、面板与强调色；下面一行名称，选中时右侧打勾、外圈是 `1.5` 的强调色。名称用 `account.preferences.theme.*`。语言一行放进带边框的卡片：图标、标题加说明、宽 `172` 的下拉；背板材质用同样的卡片，右侧放选项。完整的 43 套调色板保留在最下面。
- [x] **C9 Inbox**
  - 左栏宽改为 `min(452, max(300, 可用宽 × 0.3825))`，`1440` 宽时是 `452`。可用宽指去掉侧栏与右边距以后的宽度。
  - 标签行高 `36`；列表内边距 `6`、行间距 `2`、每行内边距 `12 × 14`；右侧标题行高 `44`，两个按钮 `22`，间距 `8`。
- [x] **C10 Windows 界面字体**（新增 `odin/src/gpu/font_windows.odin`，`font_other.odin` 改为既不是 macOS 也不是 Windows 时才编译）
  - 用 GDI，不用 DirectWrite：Odin 没有 DirectWrite 的绑定，要手写一批 COM 虚表，错一个槽位就会崩溃。GDI 能按名字选到可变字体的固定实例。CI 的 Windows Server 2025 上已确认有 `SegUIVar.ttf`，也列得出 `Segoe UI Variable Text` 与 `Segoe UI Variable Text Semibold`（31 个字符，刚好放得进 `LF_FACESIZE`）。
  - 只有非等宽的界面文字走 GDI。汉字、符号、等宽字体，以及 GDI 字体里没有的字形，仍走现在的 `stb_truetype`。两条路径按字符选择，不能一刀切；测量与绘制必须选同一条。
  - 选中字体后用 `GetTextFaceW` 核对名字，GDI 找不到时会悄悄换成别的字体。任何一步失败就整体退回现在的 Segoe UI。
  - 字形用 `GetGlyphOutlineW`：按字形编号、不做字形微调、灰度 65 级，换算成 `0–255`。横向放大 `4` 倍取样再合并，得到现有的四个 `1/4` 像素位置。步进宽度按设计单位换算，不能用取整后的宽度，否则长文本会越排越偏。基线与 `stb` 一致，中英文混排才对得齐。
  - `core:sys/windows` 里没有的几个 GDI 函数自己声明。所有 GDI 句柄在 `font_platform_destroy` 里释放。
  - 测试（只在 Windows 编译）：`SegUIVar.ttf` 存在时必须用上 GDI；大小写字母、数字、标点有位图；Semibold 与常规不同；四个 `1/4` 像素位置的重心依次右移约 `0.25`；一段文字的测量宽度等于各字符步进之和，与设计宽度的误差小于 `0.5`；汉字仍有位图；反复创建与销毁后 GDI 句柄数不增加。
  - CI 的 Windows 任务在测试之后运行画板截图，用 `actions/upload-artifact` 上传，供审查时看字体效果。给 `visual_review` 加 `--only <名称片段,…>`，CI 只渲染约十张 Windows 场景，`build.ps1` 同步支持。这一步失败不影响后面的步骤，但要在日志里看得见。
  - `design-system.md` 的字体栈写明 Windows 实际用的字体、退回条件与原因。
- [x] **C11 外壳坐标表**：新增一条测试，`1440 × 900`、macOS 与 Windows 各一遍，把下面这些区域的实际矩形与画板数值逐项比较，误差不超过 `1`：侧栏、新建与搜索两行、第一个标签、窗格、右侧控件的右缘、窗格下缘与右缘、Inbox 左右两栏、设置与账户弹窗及其导航。数值从画板的 HTML 里取，写在测试旁边并注明文件名。对不上的先改代码；确实有理由不同的写进"有意不同的地方"。
- [x] **C12 收尾**
  - 新增截图（中英文各一张）：三组（`Chat` 在左，右侧上下两组），macOS 与 Windows 各一；四组；`Chat` 上下切分；拆分窗格子菜单的可用与灰显两种；`移动到` 子菜单；`Shortcuts` 页；`Preferences` 页；`Inbox` 左栏新宽度。
  - 现有测试与截图里直接改 `split_count`、`groups` 的地方，改用一个设置布局的辅助函数。断言不能减少，也不能放宽。
  - 文档同步：`docs/architecture.md`、`docs/design-system.md`、`README.md` 里关于两组窗格、快捷键与字体的描述。

### SD-D：弹窗与页面内部对齐

文件：`odin/src/ui/board_settings.odin`、`board_home.odin`、`board_inbox.odin`、`request_card.odin`、`board_collab.odin`、`board_coding.odin`、`board_review.odin`、`board_changes.odin`、`widgets.odin`、`icons.odin`、`panes.odin`、`odin/src/gpu/font.odin`、`odin/src/sdc_test.odin`、新的 `odin/src/sdd_test.odin`、`docs/i18n-tokens.json`、`odin/tools/visual_review/main.odin`。对照画板：`SettingsNav`、`AccountNav`、`Settings`、`AccountPreferences`、`AccountKeys`、`Plugins`、`Home`、`Start`、`SessionInfo`、`Inbox`、`InboxHistory`、`InboxList`、`ElevationRequest`、`CodingTerminals`、`CodingCompact`，以及各自的 `Win*`。

前三轮只核对了外壳。SD-C 之后把画板渲染成图逐张对照，外壳的误差都在 `1 dp` 以内，差异集中在弹窗和几个页面的内部。这一轮只改排版与图标，**不改协议、插件、C ABI、控制消息与宿主**，不加没有后端的控件，不改字号（画布的字比程序内大 `2 px`，不算差异）。下面的坐标都从渲染后的画板量出，窗口 `1440 × 900`，单位 `dp`。

**先修**

- [x] **D1 一处测试什么都没测到**（SD-C 审查，复现）— `test_sdc_c2_tab_strip_scroll_and_vertical_wheel` 末尾检查"纵向滚轮不会横向滚动 Markdown 表格"，但 `transcript` 的订阅号是空的，消息没有送到，`found_tbl` 一直是 `false`，断言一次也没有执行。全仓库也只有标签条使用 `.Scroll_X`，这个循环即使收到消息也找不到东西。改成真的画出一张比窗格宽的表格，用真实滚轮事件核对三件事：表格确实显示、纵向滚轮滚动的是对话、表格自己的横向滚动（如果有）不变。不能再用"没找到就跳过"的写法；同一个文件里其他 `if x != nil` 才断言的地方一并检查，找不到就要失败。

**弹窗**（窗口坐标：弹窗左上角 `220, 112`）

- [x] **D2 设置与账户的导航**
  - 导航项高 `28`，项与项之间没有间距；分组标题高 `32`（内边距 `8 12 8 4`），文字用 `text_muted_color`、字重 `400`。图标 `15`，左内边距 `8`，图标与文字间距 `8`，文字从导航左缘 `39` 处开始。图标颜色跟随文字：选中是 `text_color`，未选中是 `text_muted_color`，不用强调色。选中项字重照旧。
  - 导航连同右侧细线一共 `212` 宽，正文从 `432` 开始（现在是 `433`）。
  - 设置的导航在 `Coding tools` 前加一个分组标题"工具"，新键 `settings.group.tools`（`Tools` / `工具`）。
  - 设置底部的 `Your Settings` 与 `Plugins` 用同一种导航行，不再用按钮样式。
  - 每一行相对弹窗左上角的 `y`（上缘，误差不超过 `1`）：

    | 设置 | y | 账户 | y |
    | :--- | ---: | :--- | ---: |
    | 标题 `Global Settings`，高 `25` | 12 | 头像与名字，高 `38`（头像 `32`，上缘 `14`） | 12 |
    | 分组：模型与 Agent | 37 | 分组：你 | 50 |
    | Model Providers | 69 | Profile | 82 |
    | Session defaults | 97 | 分组：你的偏好设置 | 110 |
    | 分组：提示词与扩展 | 125 | Preferences | 142 |
    | AGENTS.md 与 Skills | 157 | Keyboard shortcuts | 170 |
    | MCP Servers | 185 | 分组：登录与安全 | 198 |
    | 分组：工具 | 213 | Sign-ins | 230 |
    | Coding tools | 245 | | |
    | 分组：环境与安全 | 273 | | |
    | This device | 305 | | |
    | Vault 与 Backup | 333 | | |
    | Your Settings（贴底） | 608 | | |
    | Plugins（贴底） | 636 | | |

  - 窄窗口只留图标的样式不变。
- [x] **D3 正文的分组标题与卡片**
  - 新增一个共用的分组标题控件，给弹窗正文与 Plugins 页用：高 `32`，文字贴底（上内边距 `16`），字重 `400`，`text_muted_color`；到下面卡片的距离固定 `6`。标题上面不再另加间距。`ui_section_heading` 在这些地方全部换掉；Session Info 与 Inbox 等其余用处不变，没人用了就删掉。
  - 正文从弹窗顶部 `52` 处开始，左右内边距 `24`，下 `24`。所以第一个标题占 `164–196`，第一张卡片上缘是 `202`（现在是 `194`）。没有标题、直接是状态卡片的页面，卡片上缘也放在 `202`。
  - 卡片：圆角 `8`、`1` 的细线描边、没有内边距；行高单行 `44`、两行 `48`，左右内边距 `12`、间距 `12`；行与行之间是一条计入行高的 `1` 细线（两行的行距因此是 `49`），细线从卡片左缘画到右缘。
  - `Preferences`：主题卡片 `202–304`，四张等宽、间距 `10`；背板材质卡片上缘 `314`，高 `44`；`语言和地区` 标题紧接在它下面。主题名称选中时不加粗，只有对勾与外圈。语言与调色板之间的分隔线删掉。
  - `Keyboard shortcuts`：每行连同细线正好 `40`（现在是 `41`，十一行就多出 `11`）。`Coding` 组 `202–642`，`Panes` 标题 `642–674`，卡片从 `680` 开始。
  - `Model Providers`：卡片前加分组标题 `settings.providers.section`。每行左侧是 `26 × 26`、圆角 `6` 的方块，底色 `overlay_tint` 的 `0.10`，内容是提供方名称的第一个字符（字母转大写，字重 `600`），不再用 `Cpu` 图标；名称字重 `400`、`text_color`，模型数在第二行；状态胶囊高 `20`，右缘离卡片右缘 `12`。

**页面**

- [x] **D4 Plugins**
  - 内容宽 `680`、居中，上内边距 `22`、下 `40`。标题区高 `42`：左侧 `40 × 40`、圆角 `8` 的方块（底色 `overlay_tint` 的 `0.06`，里面是 `24` 的 `Puzzle` 图标），间距 `14`，右侧两行：标题；第二行是现有的状态文字（待应用的改动数，或"没有要应用的改动"），两种情况都显示。`Open in Classic` 留在最右侧。
  - 标题区下面空 `16`。应用条与重启、出错、断线提示：高至少 `44`，圆角 `6`，内边距 `12 8 8 8`，间距 `8`，只有底色没有描边（强调色、黄色、红色各 `0.14`，断线用 `overlay_tint` 的 `0.08`）；应用条左侧加 `16` 的 `Puzzle` 图标，按钮高 `28`、没有图标。
  - 分组用 D3 的标题与卡片，第二组起标题上面再空 `10`。每行左侧 `16` 的 `Puzzle` 图标，文字从卡片左缘 `40` 处开始；名称字重 `400`，状态胶囊在名称右侧；第二行是插件 id；开关 `32 × 18`，右缘离卡片右缘 `12`。出错文字接在第二行下面，行高随之增加。
- [x] **D5 Home**
  - 上内边距 `92`（从标题栏下缘算起，两个平台相同）。标志 `72`，间距 `22`，右边是字标；下面空 `24` 是一行标语（高 `30`），再空 `30` 是两栏。macOS 上依次是 `130–202`、`226–256`、`286`。
  - 字标画成矢量，不用字体：`vendor/pi/apps/roam/plugins/home/intro-blocks.ts` 的 `ROAM_LETTERS` 是 Marcellus（SIL OFL 1.1）的轮廓，`hero.tsx` 的 `WORDMARK_VIEW` 是它的坐标框。把四段路径复制到 Odin 源码并注明来源与许可；解析成 `stbtt` 的顶点，用 `stbtt.Rasterize` 按实际像素大小栅格化一次，放进字形图集，图集清空后能重新生成。宽 `298`，高按比例（约 `72`），基线与标志底边对齐，颜色 `text_color`。不能每帧重新栅格化。无障碍名称是 `Pi Roam`。
  - 两栏宽 `446` 与 `424`、间距 `44`，整体居中，左栏左缘 `263`、右栏左缘 `753`。窗口放不下时的换行或滚动规则不变。
  - 两张入口卡片各 `218 × 128`、间距 `10`、圆角 `6`；像素图案每格 `8`（`72 × 40` 与 `40 × 40`）。下面空 `22` 是 `Global`：字重 `600`、`text_color`，数量紧跟在后面，间距 `8`；再空 `8` 是列表。
  - 右栏标题字重 `600`、`text_color`，高 `23`，再空 `12` 是卡片；提供方的行用 D3 的同一个控件。两栏卡片圆角都是 `6`。
- [x] **D6 Start**
  - 整组垂直居中不变。标志 `52`，空 `16` 是标题（高 `25`），空 `26` 是 `Work on`，空 `10` 是输入框，空 `34` 是 `Show me around`。
  - `Work on` 这一行高 `28`、圆角 `6`、左右内边距 `6`、箭头 `14`、间距 `6`，没有文件夹图标、没有底色与描边，悬停时才有底色。项目名字重 `600`，其余 `400`：按 `start.work_on` 里 `{place}` 的位置拆成前后两段，两种语言都要对。没有项目时整句 `400`。
  - `Show me around` 高 `32`、直角、内边距左 `10` 右 `14`、间距 `8`、图标 `15`，底色 `background`；`1` 的描边从左到右依次是金、珊瑚、天蓝三色渐变。
- [x] **D7 Session Info 与 Inbox 的页签**
  - 把 Inbox 的页签（`build_inbox_tab_btn`）提成共用控件，Session Info 改用它：标题行高 `36`，左右内边距 `14`，页签间距 `16`，选中的下面是 `2` 的强调色线，不再是按钮样式。右侧刷新与经典模式两个按钮 `28`、图标 `14`。键盘与无障碍的选中状态不变。
  - 四个页签的内容区最宽 `860`、居中，宽窗格里不再铺满。
- [x] **D8 Inbox 列表与详情**
  - 列表每行第一行：图标、请求方名字（`text_color`）、会话名（`text_muted_color`）、时间；图标 `14`，颜色用 `text_muted_color`。没有请求方名字时在原位置显示种类。种类始终写进无障碍名称。历史行的状态胶囊与结果写在同一行，间距 `8`，结果放不下时省略。
  - 详情内容宽 `584`：外层最宽 `640`、内边距 `22 28 40`，右栏中居中（`1440` 宽时内容是 `780–1364`）。
  - 头部换成一行：左侧 `28 × 28`、圆角 `6` 的图标块（底色 `overlay_tint` 的 `0.06`，图标 `15`，`text_color`），间距 `9`；右侧两行，第一行是请求方名字（字重 `600`）加会话名，第二行是"种类 · 时间 · 在会话中打开"，历史里时间用 `inbox.closed_at`，"在会话中打开"是强调色文字链接；最右侧是状态胶囊。头部到标题空 `16`。没有会话可去时不显示链接，没有的部分连同分隔点一起省略。
  - 有了头部里的链接，删掉顶部栏右侧的 `Open in session`、标题下面的来历行与最底下的 `Context` 卡片，三处原来的行为（带锚点跳转）都由头部链接承担。`inbox.context_source` 若没有别处用，键保留。
  - 待回答详情里原来的状态胶囊（等待回答、发送中、失败等）移到头部右侧，状态与无障碍播报一个都不能少。对话里的请求卡片（`Chat_Inline`）不变。
- [x] **D9 终端列表与文件树**
  - 终端列表宽 `156`、内边距 `6`，每行高 `40`、圆角 `6`、左右内边距 `8`、间距 `8`，没有卡片底色与描边；悬停 `0.06`、选中 `0.12`（没有选中这回事就只有悬停，不要假装能选）。左侧图标 `14`，两行文字：名称、状态。运行中在行尾显示 `7` 的强调色圆点，不再在第二行画绿点。
  - 文件树的行紧挨着，去掉 `1` 的间距（行距 `26`），虚拟化的计算跟着改。
- [x] **D10 图标**（`icons.odin`）
  - 新增 `Square_Terminal`、`Refresh_CW`、`File_Plus`、`Languages`，形状照 `Icons` 画板。
  - `Terminals` 的标签、菜单项、空状态与终端列表用 `Square_Terminal`；对话里的命令仍是 `Terminal`。Changes、Files、Session Info 标题行的刷新用 `Refresh_CW`；所有"重试"仍是 `Rotate_CCW`。Changes 里新增或未跟踪的文件用 `File_Plus`。语言那一行用 `Languages`。
- [x] **D11 坐标测试与截图**
  - `sdd_test.odin`：D2 表里的每一行，D3 的标题与卡片，D4–D8 写明的坐标，按画板数值核对，误差不超过 `1`，macOS 与 Windows 各一遍（Windows 标题栏高 `48`，页面整体下移 `10`，弹窗位置不变）。找不到控件就失败。
  - Home 测试：字标只栅格化一次；图集重置后再次出现；静止后不请求帧。
  - 新增截图，中英文各一张：`Settings` 的 `Model Providers`（有数据）、`Home`、`Start`、`Plugins`（有待应用改动）、Inbox 详情、Inbox 历史、Session Info 单窗格铺满、终端列表。都用 `1440 × 900`；`Home`、`Plugins`、Inbox 详情再各加一张 Windows。`480 × 600` 下 `Home`、`Plugins` 与 Inbox 详情各一张，确认没有横向溢出。
  - 旧断言因为新布局必须改的，改成新布局的数值，不能删除或放宽。

### SD-E：SD 收尾

文件：`odin/src/ui/board_inbox.odin`、`board_collab.odin`、`board_home.odin`、`board_settings.odin`、`shell.odin`、`odin/src/engine.odin`、`odin/src/gpu/surface.odin`、`odin/src/proto/stream.odin`、`odin/src/engine_test.odin`、`s7a_test.odin`、`sdc_test.odin`、`sdd_test.odin`、新的 `odin/src/sde_test.odin`、`odin/tools/visual_review/main.odin`。对照画板：`Inbox`、`InboxHistory`、`InboxList`、`ElevationRequest`、`SettledRequest`、`SessionInfo`、`Home`，以及各自的 `Win*`。

这一轮只修 SD-D 审查发现的问题，不加新功能，**不改协议、插件、C ABI、控制消息与宿主**。按严重程度排列。

- [x] **E1 Windows CI 失败**（复现，`7e60a6b`，run `51866563214`）— `test_sdc_c2_tab_strip_scroll_and_vertical_wheel` 报 `Markdown table must be wider than the Chat pane`。表格在 macOS 字体下宽 `707`，窗格 `602`，只超出 `105`；Windows 的 Segoe UI 更窄，超出量就不够了。本机用 `-define:PI_ODIN_DEFAULT_PLATFORM=windows` 跑的仍是 macOS 字体，测不出来。把表格加到至少 `12` 列，使它在任何字体下都超过窗格宽的 `1.5` 倍，断言改成按倍数判断。`sdc_test.odin`、`sdd_test.odin` 里其他依赖文字宽度、余量又小的断言一并检查。
- [x] **E2 Inbox 详情头部的链接被挤没**（复现）— "在会话中打开"是去会话的唯一入口，但它和种类、时间一起被压缩。英文界面下窗口宽 `620`、`640` 时宽度是 `0`，`680` 时 `10`，`760` 时 `34`，`900` 时 `61`，完整宽度是 `77`；中文在 `560–680` 也不完整。`620`、`640` 时状态胶囊还超出右栏（`622` 对 `614`）。原因是窄布局按窗口宽判断（`sh.win_w < 620`），没有看详情自己的宽度。
  - 链接与分隔点不可压缩，先省略种类和时间；第一行先省略会话名，再省略请求方名字。种类与时间被省略时，完整文字仍在无障碍名称里。
  - 头部的窄布局改按详情内容宽判断：小于 `420` 时状态胶囊换到第二行，左缘与图标块对齐。待回答与历史共用这条规则。
  - 左栏宽改成一条连续的规则：`left_w = min(452, max(avail_w * 0.3825, min(280, avail_w * 0.45)))`，去掉在 `600` 处的跳变（现在窗口拉宽 `1`，左栏从 `251` 跳到 `300`）。
  - 展开侧栏后留给 Inbox 的宽度不足 `420` 时，侧栏自动收成窄条（写进 `shell_rail_is_forced_mini`，只在 Inbox 页生效）。现在窗口宽 `560` 时详情只剩 `137`。
- [x] **E3 七处测试什么都没测到**（复现）— `fmt.tprintf` 把 JSON 里的单个 `{` 当成格式指令，拼出来的是乱码，引擎解析失败后静静忽略：`sdd_test.odin` 的两条安全区消息，`s7a_test.odin` 的五条（随机步骤测试从 `78c053d` 起一直在空跑）。
  - 改成 `{{`、`}}` 或 `strings.concatenate`。在审查副本里修好后十四个相关测试都通过，没有藏着产品问题；如果这边修完有失败，先按产品问题查。
  - 防止再发生：`parse_page_message` 与 `parse_stream_frame` 收到不是合法 JSON 的文本时计数，引擎用 `host_log` 记一条警告（只写来源与字节数，**不写内容**）；`mock_host_destroy` 看到这条警告就用 `log.error` 让测试失败。故意发送坏 JSON 的测试在 `Mock_Host_State` 上显式声明。这一步可能再揭出别的空跑测试，一并修掉。
- [x] **E4 丢掉的一帧不会补画**（读代码发现）
  - 字形图集在一帧中途装满时，这一帧里没放进去的字和字标是空白；`needs_reset` 要到下一帧开头才清空图集，但没有人请求下一帧，静止的界面会一直缺字。画完后如果 `needs_reset` 为真，就再请求**一帧**；如果连续两帧都装满（一帧的字形本来就放不下），不再继续请求。
  - `gpu_surface_render_frame` 在 `.Outdated`、`.Lost` 时重新配置后返回 `false`，这一帧同样丢了。让它区分"已显示、跳过、需要重试"三种结果（`.Timeout` 也算需要重试），需要重试时保持 `v.dirty = true` 并返回 `true`，连续最多 `3` 次，成功一次就清零。放弃时必须把 `v.dirty` 设回 `false`，否则 `view_mark_dirty` 不会再请求帧，界面就卡住了。`.Occluded` 与 `.Error` 维持现状。
  - 测试：图集装满后恰好多出一帧、缺的字补上、随后静止不再请求帧；一帧本身超出图集时不会无限出帧；重试的计数与放弃用可以单独测的过程验证，不依赖真实 GPU。
- [x] **E5 Session Info 标题行在窄窗格里放不下**（复现）— 英文界面、窗格宽 `300` 时最右侧按钮超出窗格 `2`，右侧内边距也没了。窗格宽小于 `340` 时左右内边距改为 `8`、页签间距改为 `10`。
- [x] **E6 权限提升用错图标**（画板差异）— "Admin for an agent"在画板里是闪电，`inbox_kind_info` 用的是盾牌。改成 `.Zap`，待回答列表、历史、详情头部与请求卡片都会跟着变；普通的权限请求仍是 `.Shield`。
- [x] **E7 Inbox 历史行少一行原因**（画板差异）— 标题与状态行之间补上 `item.why`：样式与待回答行里的原因相同，没有内容或与标题相同时不占位置。
- [x] **E8 Home 右栏与左栏底色不一致**（SD-D 引入）— 右栏的提供方卡片和它的状态卡片（加载、出错、空）去掉底色后变成透明，左栏仍是 `background`。画板两栏都有 `background`。只在 Home 补上，设置弹窗里保持透明。
- [x] **E9 Session Info 内容的左右内边距**（画板差异）— 四个页签都改为 `24`，下 `28`（现在是 `16` 与 `20`）；窗格宽小于 `480` 时仍用 `16`。最宽 `860` 不变。
- [x] **E10 过期的说明** — `board_inbox.odin` 开头的注释还写着顶部栏有 `Open conversation`，按现在的结构改写。
- [x] **E11 测试与截图**
  - `sde_test.odin`：Inbox 详情在窗口宽 `480` 到 `1440`、每 `20` 一档，待回答与历史、中英文、两个平台都核对：链接宽度不小于文字的自然宽度，头部所有控件在右栏以内，右栏宽不小于 `220`；侧栏状态不变时左栏宽随窗口单调不减。找不到控件就失败。
  - Session Info 在 `300`、`340`、`480`、`900` 宽的窗格里，标题行所有控件都在内边距以内，两种语言都测。
  - E6、E7、E8 各一条断言（图标种类、原因文字、两栏卡片底色相同）。
  - 新增截图，中英文各一张：Inbox 待回答详情 `640`、`760`、`900` 宽，Inbox 历史 `760` 宽，Session Info 在 `300` 宽窗格里。原有截图有变化的只应是 Inbox、Home 与 Session Info，其他画面变了要说明原因。

**遗留**（不影响结果，下一轮顺手修）：`sde_test.odin` 与部分旧测试用 `fmt.tprintf` 拼好提示文字后又调用 `pi_odin_view_*`，后者会清空 `context.temp_allocator`，测试失败时提示文字是乱码。

**完成标准**
1. 上面差异表的每一行都已对齐，或写明为什么暂时不对齐。
2. 新增截图与设计稿并排对照，外壳各区与 SD-D 列出的弹窗、页面位置误差不超过 `1 dp`。画布的界面字号比程序内大 `2 px`，不算差异。
3. Odin 测试覆盖：两个平台的快捷键写法、修饰键精确匹配、`Ctrl+Alt+G` 与 `AltGr`、安全区缺失与全屏时的标题栏高；窗格树与上游逐步一致。
4. 真机：Windows 上 `F5` 与 `Ctrl+Alt+G` 在两种模式下都能来回切换；最大化、还原、全屏后标题栏没有错位。
5. 界面上每个快捷键标注都能触发对应动作。
6. 统一验证命令全绿，包括默认平台设为 Windows 的那一遍；CI 四个任务全绿。

---

## 10. S8+：工程深度（M4）

按价值排序，每项单独立项，动工前补完整的范围与完成标准。

| 顺序 | 项目 | 要点 |
| :---: | :--- | :--- |
| 1 | **终端 PTY** | 走公开的 `v1/server/environments`：`reachMachine(...).terminals.attach`。上游页面用的 attach socket 不对插件公开。终端的 scope 与标签格式由插件复刻，升级上游时要核对。Odin 侧新增 `terminal_emu.odin` |
| 2 | **`⌘K` 真检索** | `v1/search` 的 `SessionSearch.search` |
| 3 | **提权（G4 余项）** | `elevation` 表单、期限选择、`session.elevations`、`Take back`（`SessionElevations`）。批准会授予 Admin，表单必须显示位置与期限 |
| 4 | **Changes 进阶（G6 余项）** | 提交区间、`Shift` 选择、真实评审评论（`Vcs`） |
| 5 | **Rail 与 Things（G1、G2 余项）** | `access`（`RowAccess`）标记、Things 三态、`session.things`、`things.create`。侧栏结构本身在 SD 完成 |
| 6 | **设置闭环（G8、G9 余项）** | 枚举设置、插件更新、Radius、引导、`Create…` |
| 7 | **分享与登录设备（G7、G5）** | 登录链接等同凭据，不得写入日志。在此之前走经典模式 |
| 8 | **代码着色** | 对话代码块、文件查看器、差异三处共用一套颜色，画板已给出配色 |

---

## 11. 风险

| 风险 | 应对 |
| :--- | :--- |
| 上游私有逻辑的复制品失效：终端标签格式、`contextOf` 算法 | 在代码处标明来源文件；每次升级上游时列为固定核对项 |
| `elevation`、`thing`、`sign-in` 的审批问题来自读代码，尚未对真实服务器复现 | 至今未做。S1 验收前各触发一次，结果写进测试说明 |
| 附录 B 的地址由上游路由代码推出，尚未在真机上逐条打开 | S1-A4 逐条验证后更新附录 |
| Windows 只有 CI、没有真机时，IME 与材质问题会漏过 | S6 与 MVP 验收必须有真机结果，没有就不算完成 |
| `SD` 与 S4、S7 都会碰 `shell.odin`、`menu.odin` | 已按先后错开：S4–S7 完成后才开始 `SD-A` |
| Windows 外壳目前没有真机截图，稿子的数值来自代码与上游源码 | SD-A 的 A10 先在离屏截图里喂真实安全区，再上真机核对 |
| S1 期间审批都要切到经典模式，操作变多 | 深链直接落到该请求；S4 恢复 `question` |

---

## 附录 A：G1–G10 归属

| 编号 | MVP（S1–S7、SD） | S8+ |
| :---: | :--- | :--- |
| G1 | 清除假数据（S1）、Rail 新结构（SD） | `access` 标记 |
| G2 | 清除假 Things（S1）、标签条与 `+` 菜单（SD） | `session.things`、`things.create`、未打开圆点 |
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
| 会话的 Changes | `/at/w/<session>/-/~side/pi.vcs.changes?app=pi.coding.app` |
| 会话的 Files | `/at/w/<session>/-/~side/pi.files.pane?app=pi.coding.app` |
| 会话的 Terminals | `/at/w/<session>/-/~side/pi.terminals.pane?app=pi.coding.app` |
| 会话的 Session Info | `/at/w/<session>/-/~side/pi.debug.session-info?app=pi.coding.app` |
| 全局或项目设置 | `/at/w/<workspace>/settings`，全局设置用根工作区 |
| 会话设置 | `/at/w/<session>/-/~side/pi.coding.session-settings?app=pi.coding.app` |
| Home | `/?app=pi.home.app` |
| 新手引导 | `/?app=pi.onboarding.app` |
| Plugins | `/?app=pi.chrome.plugins` |
| 个人设置 | 当前地址加 `modal=pi.chrome.me` |

## 附录 C：诚实性测试的禁用文本

空 `Stream_Store` 下，以下文本出现在任何画面都算失败：

`Click`、`Anthropic`、`OpenAI`、`Claude Opus`、`Claude Sonnet`、`Claude Haiku`、`claude-opus`、`GPT-5`、`feat/glass-menu`、`menu.odin`、`glass_blur`、`popup_reveal`、`Lin · `、`CH 91%`、`$0.42`、`$0.06`、`18.4K`、`2 running`、`2 个会话`、`10 things`、`思考了 12`、`Summary #3`、`Turn 7`、`Glass spec`、`Menu flow`、`Frame budget`、`odin test`、`visual_review`、`figma-local`、`sentry`

2026-12-24 的探针结果：8 个路由中有 6 个、10 个 pane 的全部画面命中，只有空的 Inbox 与经典模式回退页干净。Inbox 的假内容要有条目才会出现，所以 A8 还需要用一条真实类型的 `question` 与一条 `elevation` 各渲染一次。

## 附录 D：画板与代码对照

画板都在 [`design/canvas/`](design/canvas/README.md)，下表省略 `.dc.html`。每张都有对应的 `Win` 版本，例如 `Main` 与 `WinMain`。外壳部分统一由 SD 对齐，"迭代"一列指画板内容。

| 代码 | 画板与组件 | 迭代 |
| :--- | :--- | :---: |
| `titlebar.odin`、`shell.odin` | `WinShell`、`WindowActions`、`CaptionButtons`、`Rail`、`RailCompact`、`CodingCompact` | SD |
| `panes.odin` | `CodingAddView`、`AddViewMenu`、`Tab` | SD |
| `menu.odin`：右键菜单、下拉框 | `Menus`、`ContextMenu`、`Dropdown`、`MenuItem` | SD；模型下拉框 S4 |
| `menu.odin`：命令面板 | `Palette`、`CommandPalette`；消息搜索 `PaletteMessages`、`MessageSearch` | S2；消息搜索 S8+ |
| `board_chat.odin`：对话 | `Main`、`Transcript`、`Composer`、`QueuedMessage`、`RequestCard`、`SettledRequest`、`ChatDock` | S4、S5、S6 |
| `board_review.odin`、`board_changes.odin`：审阅 | `CodingBranch`、`ChangesPane`、`FilesPane`、`PathMenu`；评审线程 `ReviewThread` | S2、S7；评审线程 S8+ |
| `board_coding.odin`：终端、会话设置 | `CodingTerminals`、`CodingSessionSettings` | S8+，之前是经典模式卡片 |
| `board_coding.odin`：提权 | `CodingElevated`、`ElevationPopover`、`ElevationRequest` | S8+ |
| `board_inbox.odin` | `Inbox`、`InboxList`、`InboxHistory`、`InboxConversation` | S4 |
| `board_home.odin` | `Home`、`Start`、`StartComposer`、`LocationMenu` | S2 |
| `board_home.odin` | `HomeRadius`、`HomeTour`、`TourCard`、`StartCreateFolder` | S8+ |
| `board_settings.odin` | `Plugins`、`Settings`（Model Providers）、`SettingsNav`、`AccountNav`、`AccountPreferences`、`AccountKeys` | S2；快捷键页 SD |
| `board_settings.odin` | `SettingsTools`、`SettingsProject`、`AccountDevice`、`DeviceLink`、`Share`、`SharePanel` | S8+，之前是经典模式卡片 |
| `board_collab.odin` | `SessionInfo` | S2 |
| `board_collab.odin` | `DocMarkdown`、`DocCanvas`、`DocWidget` | 经典模式卡片 |
| `widgets.odin`、`theme.odin`、`icons.odin` | `Button` 等 15 张元素画板；`Colors`、`Typography`、`Icons`、`Spacing`、`Glass`、`Motion` | 随用到的迭代 |
| `i18n.odin`（S1-A 新增） | 语言下拉见 `AccountPreferences`；全部画板的界面文字见 `i18n-tokens.json` | S1；下拉 S2 |
| `theme.odin`、`gpu/`：主题与材质 | `Theme*` 6 张、`WinLight`、`WinAcrylic`、`WinMenusLight`、`Backdrop` | 每个迭代都抽查深色与浅色 |
