# Pi Roam Remastered (`pi-roam-odin`)

用 Odin + WebGPU 重制官方 Pi Roam 的内置界面。Odin 原生层与隐藏的官方 WebView 在同一窗口内，用 `F5`（macOS 另有 `⌥⌘G`）切换。数据全部由本仓库的标准插件 `clickpm.odin` 提供。

本文件适用于所有编码 Agent。文档与回复用中文，代码注释与标识符用英文。

## 开工前先读

| 要做的事 | 先读 |
| :--- | :--- |
| 任何功能开发 | [`docs/iterations.md`](docs/iterations.md)：当前迭代、文件分工、完成标准 |
| 委派、检查、提交或审查一轮开发 | [`docs/workflow.md`](docs/workflow.md)：角色、步骤、提示词模板 |
| 改协议或数据面 | [`docs/protocol.md`](docs/protocol.md) |
| 改 Odin 界面 | [`docs/design-system.md`](docs/design-system.md)、[`.agents/skills/odin-ui-craft/SKILL.md`](.agents/skills/odin-ui-craft/SKILL.md)，以及 `docs/iterations.md` 附录 D 里对应的[画板](docs/design/canvas/README.md)，macOS 与 `Win*` 两套都看 |
| 改 Odin 内存、C ABI 或 `vendor:wgpu` | [`.agents/skills/odin-ui-craft/references/odin-idioms.md`](.agents/skills/odin-ui-craft/references/odin-idioms.md) |
| 改宿主、切换或标题栏 | [`docs/architecture.md`](docs/architecture.md) |

规范冲突时：最新设计稿优先于现有代码，不一致就改代码；设计稿与设计令牌优先于 `odin-ui-craft`；`iterations.md` 优先于 `usability-roadmap.md`。设计稿里的会话、模型、费用等是示例内容，不受此条约束，按硬性规则第 2 条处理。

## 硬性规则

1. **零分叉。** `vendor/pi` 是只读子模块，不改、不在里面生成文件。后端能力只走 `plugin/` 和 `@earendil-works/pi-roam/v1/*`。
2. **不造假。** 不写示例数据当兜底，不显示没有发生的成功提示，不放点了没反应的按钮。没有数据就显示空态，没有接后端的功能显示经典模式卡片并深链过去。
3. **不替用户作答。** 审批、提问、插件开关等写操作只能来自用户的明确选择。答案与选项对不上时报错，不能挑一个默认值。
4. **不发明上游能力。** 用到的方法先在 `vendor/pi/apps/roam` 的契约里找到。测试的 mock 只能有契约里存在的方法。
5. **双端同步。** 改 `odin/abi/pi_odin.h` 或控制面消息时，macOS 与 Windows 宿主在同一次改动里更新。
6. **空载零帧。** 界面静止后不得继续请求帧。

## 目录

| 路径 | 内容 |
| :--- | :--- |
| `plugin/` | 插件。`protocol.ts` 定义帧与校验，`stream.ts` 适配上游契约，`web.tsx` 与 `probe.ts` 是隐藏页探针 |
| `odin/abi/pi_odin.h` | Swift 与 C# 共用的 C ABI v1 |
| `odin/src/engine.odin` | 视图生命周期、传输事件、按需出帧 |
| `odin/src/proto/stream.odin` | 帧解析、`Stream_Store`、请求构造 |
| `odin/src/ui/` | 布局、控件、菜单与各画板（`board_*.odin`） |
| `odin/src/{gpu,ime,a11y}/` | 渲染与字体、输入法、无障碍 |
| `hosts/macos/`、`hosts/windows/` | SwiftUI + Metal、WinUI 3 + DX12 薄宿主 |
| `docs/i18n-tokens.json` | 界面文字的中英文对照，编译期嵌入 Odin |
| `odin/tools/visual_review/` | 离屏渲染画板截图，输出到 `.artifacts/visual-review/` |
| `odin/tools/markdown_cases/` | 用上游解析器生成 Markdown 对照用例 |

## 命令

在仓库根目录执行：

```bash
bash scripts/check-zero-fork.sh

# Odin：先快速检查，再跑全部测试
odin check odin/src -no-entry-point
odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1
odin test odin/src -all-packages -define:ODIN_TEST_THREADS=1 -define:PI_ODIN_DEFAULT_PLATFORM=windows
bash scripts/check-windows-target.sh
odin test odin/src -all-packages -define:ODIN_TEST_NAMES=pi_odin.<test_name>   # 单个测试

# 插件：check 需要 Node >= 26.15.1
(cd plugin && npm install --ignore-scripts)
(cd plugin && npm run check && npm test)

# macOS 宿主：先重编静态库
make -C odin && (cd hosts/macos && swift test --manifest-cache none)

# 画板截图
make -C odin visual-review
```

Windows 用 `.\scripts\check-zero-fork.ps1` 与 `.\odin\build.ps1 -Test`，宿主测试是 `hosts/windows/PiRemastered.Tests`（控制台程序）。

## 容易踩的坑

- **`swift test` 全绿不代表测到了当前的 Odin 代码。** 没有 `odin/build/libpi_odin.a` 时会改用 C shim，有旧库时会链接旧库，SwiftPM 还会缓存这个判断。
- **`odin check -vet` 目前过不了。** `ui`、`proto` 等包有历史遗留的未使用导入与变量遮蔽。不要新增，也不要顺手大范围清理。
- **mock 测不出上游的拒绝与"还没读完"。** 新增或修改主题、方法时，在 `plugin/test/live.test.ts` 里对真实 Pi 跑一遍（`npm test` 已包含）。由真实 Pi 生成的 fixture 用 `UPDATE_FIXTURES=1` 更新，不手改。
- **测试里拼 JSON 容易发出坏消息。** `fmt.tprintf` 把单个 `{` 当格式指令，要写 `{{`、`}}` 或用 `strings.concatenate`；`pi_odin_view_*` 返回前会清空 `context.temp_allocator`，之后还要用的字符串先克隆。发出坏 JSON 会让测试失败，故意发送时设 `Mock_Host_State.allow_invalid_json`。
- **插件发送的时间是毫秒整数。** fixture 必须用真实类型，用 `"2m ago"` 这类字符串会掩盖解析错误。
- **经典模式的地址有固定语法。** `-` 之后才是应用自己的路径，例如 `/-/~inbox?app=pi.coding.app`；`/~inbox` 是无效地址。完整清单见 `docs/iterations.md` 附录 B。
- **上游请求作答后不能撤回。** "5 秒撤销"只能用延迟发送实现。
- **快捷键标注必须真的能用。** 先在 `shell_handle_key` 实现动作，再显示标注。Windows 写作 `Ctrl+Alt+Shift+键`，`AltGr` 等于 `Ctrl+Alt`，不能误触发。
- **不要改 `docs/design/canvas/`。** 里面的文件与 Claude 设计画布逐字节一致，改稿在画布里做，再导出覆盖。
- **隐藏页是唯一的路由权威。** 跳转用 `navigate_to_route`，不要直接写 `store.route_kind`。
- **键码是平台原生的。** Windows 宿主发 `VK_*`，macOS 宿主发 `kVK_*`，同一个数字含义不同（13 在 Windows 是 Enter，在 macOS 是 `W`）。判断按键用 `key_is`，测试用 `ui.key_code_for`，不写死数字。

## 协议改动顺序

1. 先改 `docs/protocol.md`，写明字段、类型与上游来源。
2. 同时改 `plugin/protocol.ts`、`plugin/stream.ts` 与 `odin/src/proto/stream.odin`。
3. 两端都补测试，优先共用同一份 JSON fixture。

`PROTOCOL_VERSION` 保持 `1`，只加可选字段，不改已有字段的含义。

## 代码约定

- **Odin**：Tab 缩进；类型 `Ada_Case`，过程与变量 `snake_case`，常量 `SCREAMING_SNAKE_CASE`。每帧的临时字符串用 `context.temp_allocator`，跨帧保存的必须克隆并在 `*_destroy` 里释放。`odin test` 报告的泄漏一律修掉。
- **界面文字**：先写进 `docs/i18n-tokens.json` 的 `en` 与 `zh-Hans`，Odin 代码只引用键。中文术语以 `vendor/pi/apps/roam/plugins/translations/catalogs/zh-Hans/GLOSSARY.md` 为准，后端内容不翻译。
- **TypeScript**：由 Biome 与 `tsc` 约束，提交前运行 `npm run format`。持有的 Chord 引用必须在 `finally` 或 teardown 里释放。
- **注释**：解释原因与限制，不复述代码。

## 开发流程

开发按 [`docs/workflow.md`](docs/workflow.md) 一轮一轮进行，角色由用户指定，不固定用哪个 Agent：

- **主会话**写方案、委派、检查、提交、审查，不写功能代码。
- **开发者**按 `docs/iterations.md` 的小节写代码与测试，不提交、不推送。
- 审查发现的问题写进下一轮小节的最前面，由开发者先修再做新功能。

收到委派提示词的就是开发者；用户直接交代任务、没有指定开发者时，按"完成一项改动"处理。

## 完成一项改动

1. 达到 `docs/iterations.md` 里该任务的完成标准。
2. 相关命令全部通过。没跑的要说明原因，尤其是 Windows 与真机项。
3. 勾选 `docs/iterations.md` 的任务；行为或字段变化同步更新对应文档。
4. 提交、推送与创建 PR 只在用户要求时进行；用户启动了开发流程时，由主会话每轮提交并推送。提交信息沿用现有格式，例如 `fix(ui): …`、`docs(design): …`。
5. 这是公开仓库。令牌、登录链接、个人信息与内网地址不得写入代码、文档或日志。
