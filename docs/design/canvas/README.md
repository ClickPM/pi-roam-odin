# 设计画布源文件

Claude 设计画布《Pi Roam Remastered 设计稿》的源文件，由 [`../prototype/index.html`](../prototype/index.html) 拆分而来，共 121 张画板。文件与画布逐字节一致。

| 页 | 画板 | 内容 | 文件（省略 `.dc.html`） |
| :--- | ---: | :--- | :--- |
| macOS 外壳 | 30 | 30 张 `1440×900` 界面状态，按原型 7 个板块编号，相关入口之间用链接跳转 | `Main`、`CodingBranch`、`CodingElevated`、`CodingAddView`、`CodingCompact`、`CodingSessionSettings`、`CodingTerminals`、`Menus`、`Palette`、`PaletteMessages`、`Inbox`、`InboxHistory`、`InboxConversation`、`Start`、`StartCreateFolder`、`Home`、`HomeRadius`、`HomeTour`、`Settings`、`SettingsTools`、`SettingsProject`、`AccountDevice`、`AccountKeys`、`AccountPreferences`、`Share`、`Plugins`、`DocMarkdown`、`DocCanvas`、`DocWidget`、`SessionInfo` |
| Windows 外壳 | 34 | 外壳规格，同样 30 张界面的 Windows 版，另有浅色与 Acrylic 三张 | `WinShell`、`Win` 加上上一行的同名文件，如 `WinMain`、`WinInbox`，以及 `WinLight`、`WinAcrylic`、`WinMenusLight` |
| 组件 | 30 | 可复用组件，由界面画板引用 | `Rail`、`RailCompact`、`Backdrop`、`WindowActions`、`CaptionButtons`、`Transcript`、`ChangesPane`、`FilesPane`、`InboxList`、`QueuedMessage`、`SettledRequest`、`ReviewThread`、`ChatDock`、`Composer`、`StartComposer`、`RequestCard`、`ElevationRequest`、`ContextMenu`、`PathMenu`、`AddViewMenu`、`LocationMenu`、`ElevationPopover`、`Dropdown`、`CommandPalette`、`MessageSearch`、`SharePanel`、`TourCard`、`SettingsNav`、`AccountNav`、`DeviceLink` |
| 元素 | 15 | 可调元素与全状态表 | `Button`、`IconButton`、`StatusChip`、`Toggle`、`CheckRow`、`Segmented`、`Tab`、`MenuItem`、`Avatar`、`Toast`、`Field`、`ButtonStates`、`ControlStates`、`FeedbackStates`、`ListStates` |
| 基础规范 | 6 | 颜色、字体、图标、间距、毛玻璃、动效 | `Colors`、`Typography`、`Icons`、`Spacing`、`Glass`、`Motion` |
| 主题 | 6 | 其余三套主题、Acrylic 材质与浅色菜单、Inbox | `ThemeMerinoDark`、`ThemeDefaultLight`、`ThemeMerinoLight`、`ThemeAcrylic`、`ThemeMenusLight`、`ThemeInboxLight` |

- `canvas.json`：画布索引，记录分页、画板的位置和尺寸，以及分组标题。
- `glass-odin.css`：四套主题的颜色变量、毛玻璃和共用样式。各画板都引用它，换色在这里改；`Colors` 画板上写出的色值是文字，要一并更新。
- `assets/`：四张窗口背板图。

## 查看

`.dc.html` 需要画布提供的 `support.js` 才能渲染，直接用浏览器打开只会看到未填值的模板。离线查看用 [`../prototype/index.html`](../prototype/index.html)。

## 与原型的关系

- 完整交互以原型为准。画布上可操作的只有级联菜单（安全三角、`200 ms` 等待、10× 慢放）、下拉、语言切换、开关、勾选、分段切换、侧栏条目显示和动效重播，排队消息编辑、审批撤销等流程是静态画面。
- `AccountPreferences` 的语言下拉可以切换，对话框里的文字随之变成中文或英文；其余画板的中英混排只是示意，两种语言的正式文字见 [`../../i18n-tokens.json`](../../i18n-tokens.json)。
- 画布没有 `1:1 dp` 开关：界面字号比程序内 `dp` 值大 `2 px`。
- Windows 外壳以画布为准，原型里的 Windows 模式只换了窗控，没有跟进下面这些差异。
- 主题和材质按画板单独设置，跳转后不沿用。

## 两套外壳

每张界面和相关组件都有 `platform` 选项（`macOS` / `Windows`），两端差异写在同一个文件里。`Win*.dc.html` 只是把同名界面以 Windows 外壳引用一次，改内容只需改原文件。

| 项目 | macOS | Windows | 依据 |
| :--- | :--- | :--- | :--- |
| 标题栏高 | `38` | `48` | `PiWindow.xaml.cs` 的 `TitleBarHeightOption.Tall`，`titlebar.odin` 按宿主上报值取高 |
| 窗控 | 左侧三圆点 | 右侧三键 `138 × 48`，左侧留 `8` | `WINDOWS_CAPTION_INSET`、`SafeAreas.Gap` |
| 标签 | 高 `32`，贴底 | 高 `32`，贴底；放不下时未选中的只留图标 | `shell.odin` 的 `icon_only_inactive` |
| 快捷键 | `⇧⌘F` | `Ctrl+Shift+F`，依次为 Ctrl、Alt、Shift | 上游 `key-events.ts` 的 `otherModifiers` |
| 界面字体 | SF Pro Text、PingFang SC | Segoe UI Variable Text、Segoe UI | `design-system.md` 字体栈 |
| 完整路径 | `/Users/…` | `C:\Users\…`；主目录内仍写 `~/…` | 上游 `pathLabel` |

## 背板图

`Backdrop.dc.html` 里的图片地址是画布上传后的编号，在仓库里不指向文件。把画布搬到别处时，先上传 `assets/` 里的图，再替换这四个编号：

| 文件 | 编号 |
| :--- | :--- |
| `assets/wall-mica-dark.jpg` | `/_blob/14bc94df3b1e2b317f4504ada71857c6` |
| `assets/wall-mica-light.jpg` | `/_blob/3db39de31ec14248cb19540e48c8dc90` |
| `assets/wall-acrylic-dark.jpg` | `/_blob/1bb6bdde3911ea2bc6808efba8e7539b` |
| `assets/wall-acrylic-light.jpg` | `/_blob/54f83fa733c671e632ac9a97b2bf2e3b` |
