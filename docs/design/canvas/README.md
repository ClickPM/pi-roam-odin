# 设计画布源文件

Claude 设计画布《Pi Roam Remastered 设计稿》的源文件，由 [`../prototype/index.html`](../prototype/index.html) 拆分而来，共 85 张画板。文件与画布逐字节一致。

| 页 | 画板 | 内容 | 文件（省略 `.dc.html`） |
| :--- | ---: | :--- | :--- |
| 画板 | 29 | 29 张 `1440×900` 界面状态，按原型 7 个板块编号，相关入口之间用链接跳转 | `Main`、`CodingBranch`、`CodingElevated`、`CodingAddView`、`CodingCompact`、`CodingSessionSettings`、`CodingTerminals`、`Menus`、`Palette`、`PaletteMessages`、`Inbox`、`InboxHistory`、`InboxConversation`、`Start`、`StartCreateFolder`、`Home`、`HomeRadius`、`HomeTour`、`Settings`、`SettingsTools`、`SettingsProject`、`AccountDevice`、`AccountKeys`、`Share`、`Plugins`、`DocMarkdown`、`DocCanvas`、`DocWidget`、`SessionInfo` |
| 组件 | 29 | 可复用组件，由界面画板引用 | `Rail`、`RailCompact`、`Backdrop`、`WindowActions`、`Transcript`、`ChangesPane`、`FilesPane`、`InboxList`、`QueuedMessage`、`SettledRequest`、`ReviewThread`、`ChatDock`、`Composer`、`StartComposer`、`RequestCard`、`ElevationRequest`、`ContextMenu`、`PathMenu`、`AddViewMenu`、`LocationMenu`、`ElevationPopover`、`Dropdown`、`CommandPalette`、`MessageSearch`、`SharePanel`、`TourCard`、`SettingsNav`、`AccountNav`、`DeviceLink` |
| 元素 | 15 | 可调元素与全状态表 | `Button`、`IconButton`、`StatusChip`、`Toggle`、`CheckRow`、`Segmented`、`Tab`、`MenuItem`、`Avatar`、`Toast`、`Field`、`ButtonStates`、`ControlStates`、`FeedbackStates`、`ListStates` |
| 基础规范 | 6 | 颜色、字体、图标、间距、毛玻璃、动效 | `Colors`、`Typography`、`Icons`、`Spacing`、`Glass`、`Motion` |
| 主题 | 6 | 其余三套主题、Acrylic 材质与浅色菜单、Inbox | `ThemeMerinoDark`、`ThemeDefaultLight`、`ThemeMerinoLight`、`ThemeAcrylic`、`ThemeMenusLight`、`ThemeInboxLight` |

- `canvas.json`：画布索引，记录分页、画板的位置和尺寸，以及分组标题。
- `glass-odin.css`：四套主题的颜色变量、毛玻璃和共用样式。各画板都引用它，换色在这里改；`Colors` 画板上写出的色值是文字，要一并更新。
- `assets/`：四张窗口背板图。

## 查看

`.dc.html` 需要画布提供的 `support.js` 才能渲染，直接用浏览器打开只会看到未填值的模板。离线查看用 [`../prototype/index.html`](../prototype/index.html)。

## 与原型的关系

- 完整交互以原型为准。画布上可操作的只有级联菜单（安全三角、`200 ms` 等待、10× 慢放）、下拉、开关、勾选、分段切换、侧栏条目显示和动效重播，排队消息编辑、审批撤销等流程是静态画面。
- 画布没有 `macOS / Windows` 窗控切换和 `1:1 dp` 开关：固定为 macOS 窗控，界面字号比程序内 `dp` 值大 `2 px`。
- 主题和材质按画板单独设置，跳转后不沿用。

## 背板图

`Backdrop.dc.html` 里的图片地址是画布上传后的编号，在仓库里不指向文件。把画布搬到别处时，先上传 `assets/` 里的图，再替换这四个编号：

| 文件 | 编号 |
| :--- | :--- |
| `assets/wall-mica-dark.jpg` | `/_blob/14bc94df3b1e2b317f4504ada71857c6` |
| `assets/wall-mica-light.jpg` | `/_blob/3db39de31ec14248cb19540e48c8dc90` |
| `assets/wall-acrylic-dark.jpg` | `/_blob/1bb6bdde3911ea2bc6808efba8e7539b` |
| `assets/wall-acrylic-light.jpg` | `/_blob/54f83fa733c671e632ac9a97b2bf2e3b` |
