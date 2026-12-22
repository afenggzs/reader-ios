# iOS 界面设计方案（安全区 / 大 R 角 / 灵动岛）

iOS 壳仍然使用 `网页版/epub分支/reader-prototype.html` 作为唯一页面源，但 iPhone 的
**灵动岛 / 刘海** 和 **屏幕大 R 角** 会让贴边内容被物理遮挡或切角。因此 iOS 副本在
`sync_page.py` 里**自动追加 `<style id="ios-ui">` + 灵动岛识别脚本 `<script id="ios-ui-detect">`**，
网页版源文件保持不动（安卓和浏览器共用，不加载这段）。以后每次同步网页版只要跑
`python3 sync_page.py`，下面这套规则就会自动带上，不需要再手改 `Resources/index.html`。

> 原则：**背景全屏铺满，内容只待在安全区内**。所有需要避让的元素统一读环境变量
> `env(safe-area-inset-*)`，不在规则里写死机型像素；换新 iPhone 不用改代码。

## 1. 安全区取值

| 变量 | 来源 | 典型值（竖屏） | 用途 |
|---|---|---|---|
| `--safe-top` | 页面原有 `env(safe-area-inset-top)` | 刘海 44–47px / 灵动岛 54–62px | 三屏顶部、菜单顶栏、目录头 |
| `--safe-bottom` | 页面原有 `env(safe-area-inset-bottom)` | 带 home 指示条 34px；无则 0 | 三屏底栏、菜单/二级面板、目录列表底部 |
| `--ios-safe-top` | `env(safe-area-inset-top)` | 同上 | 阅读页章节小标题 + 正文顶边 |
| `--ios-safe-bottom` | `env(safe-area-inset-bottom)` | 同上 | 菜单/面板/目录底部 |
| `--ios-corner-lift` | `max(0px, calc(var(--ios-safe-bottom) - 20px))` | 34 → 14px；0 → 0px | 阅读页页脚抬离底角的距离 |
| `html.ios-island` | **原生**按 `view.safeAreaInsets.top >= 54` 判定并挂 class（`ReaderViewController.applyPageInsetsIfNeeded`）；页面脚本 `ios-ui-detect` 仅兜底 | 灵动岛机有，刘海机没有 | 启用阅读页顶部两侧耳朵布局（见下） |

> 原生在 `didFinish` / 首帧布局后还会把 `--ios-safe-top` / `--ios-safe-bottom` 直接写成
> `xx px` 内联到 `<html>` 上（值取自 `view.safeAreaInsets`，只增不减）。实测 WebKit 里
> 页面自己用 JS 读 `env()` / 临时 div 量 `env()` 的判定在真机（LiveContainer）上没生效，
> 所以**以原生写入为准**，页面脚本只用于浏览器预览。

## 2. 各区域规则

### 阅读页（唯一全屏沉浸、原先没让安全区的一屏）
- **灵动岛机型（`html.ios-island`，`safe-area-inset-top ≥ 54px`）——顶部两侧「耳朵」放信息**：
  沉浸后系统状态栏隐藏，灵动岛左右两块顶部空间空着，改成：
  - **左耳**：章节小标题（`.rp-chapter`）移进 `0 ~ safe-top` 这一带，与灵动岛垂直居中，
    左边与正文左缘对齐（`--rp-pad-x` = 20px）。元素改成 `display:block`、
    `width: calc(50% - 71px)`（灵动岛固定 126px 宽、水平居中 → 左缘 `50% - 63px`，再留 8px），
    长标题自动省略号；`height: calc(safe-top + 6px)`、`line-height: safe-top`。
  - **右耳**：电量 + 时间（`.r-batt`）从页脚搬到灵动岛右侧，`position:absolute; top:0; right:20px;
    height: safe-top`，与灵动岛垂直居中；右边与正文右缘对齐（20px）。
    做法：`html.ios-island .rp-shell{position:relative}` + `.rp-status{position:static}`，
    让 `.r-batt` 相对整页定位；页脚 `.mid` 的 `left:50%` 改以 `.rp-shell` 为基准，页脚本就占满
    整宽并贴底，所以页码仍然水平居中、三栏基线不变（页脚左侧从此留空）。
  - **正文起点**：`.rp-chapter` 高度只剩 `safe-top + 6px`，章首页大标题从 `safe-top + 6px` 开始，
    普通页正文从 `safe-top + 10px` 开始，都在灵动岛下方（59px 机型上大标题顶边 67px、
    普通页首行 71px，岛底 48px），不再浪费一整条小标题高度。
  - 开机/转动/页面加载完成时由**原生**按 UIKit `safeAreaInsets.top >= 54px` 直接挂
    `html.ios-island` 并写 `--ios-safe-top` / `--ios-safe-bottom`（`ReaderViewController.swift`）；
    注入脚本 `ios-ui-detect` 只在本机浏览器预览时兜底。**刘海机型（44/47px）不挂这个 class，
    继续走下面的原布局**。改完这层后要给 `<html>` 加样式只在原生方法里改，别依赖页面 JS 量 env。
- **顶部灵动岛（刘海机型 / 非 `ios-island` 回退）**：`.rp-chapter` 的 `height` 加上
  `--ios-safe-top`、`padding-top` 加上 `--ios-safe-top`，左上章节小标题从 `safe-top + 6px` 开始，
  正文顶边从 `safe-top + 36px` 开始，整块避开灵动岛/刘海。
  高度做在 `.rp-chapter` 自己身上：`paginate()` 用 `offsetHeight` 量章节标题区高度
  来算正文可用高度（`H - chH - stH`），所以分页会自动少排相应行数，**不用改分页 JS**。
- **底部大 R 角**：`.rp-status` 的 `height` / `padding-bottom` 加上 `--ios-corner-lift`，
  绝对定位的页码 `.mid` 的 `bottom` 也同步加 `--ios-corner-lift`，三栏保持同一基线。
  带 home 指示条的机型上页脚文字下沿距屏底约 20px，左右 23px 处已在大 R 角圆弧以内，
  不再被切角；页脚仍贴近底部，不会为了避让多空出整条 home 指示条的高度。
  页脚高度同样由 `paginate()` 的 `offsetHeight`（`stH`）自动计入分页。
- **顶部/底部之外**：`.rp-chapter-big`、`.rp-body` 保持原样；背景图 `.reader-page` 仍
  铺满整屏（`inset:0`），安全区只约束文字，不缩背景。

### 三屏（书架 / 导入 / 我的）
- 顶部：页面原有 `--screen-pad: calc(10px + var(--safe-top))`（手机断点）。
- 底部：页面原有 `.bottom-nav{ height: calc(var(--nav-h) + var(--safe-bottom));
  padding-bottom: calc(6px + var(--safe-bottom)); }`。
- 这两处原本就会吃 `env()`，**iOS 补丁不再重复写**，避免叠加。

### 菜单 / 二级面板 / 目录
- 菜单顶栏：页面原有 `padding-top: var(--bar-pad)`，手机断点为 `10px + safe-top`。
- 目录头 / 关闭按钮：页面原有 `calc(24px + safe-top)`、`calc(22px + safe-top)`。
- **iOS 补充**：`#menu .bottom-panel` 与 `.sub-panel` 的 `padding-bottom` 加
  `--ios-safe-bottom`（否则图标行/面板底部压到 home 指示条和底角）；
  `#toc .toc-list` 的 `padding-bottom` 加 `--ios-safe-bottom`（最后一条目录能滚出来）。

## 3. 以后新增/同步界面时的检查清单

1. 新元素贴在**屏幕顶边** → 用 `var(--safe-top)`；灵动岛机型的**短提示**（单行、可省略）
   才放左右耳，位置用 `safe-top` 居中、宽度按 `calc(50% - 71px)` / `right:20px` 让开岛体；
   正文、大标题等多行内容一律从 `safe-top` 下方开始，不进耳朵。
   贴在**屏幕底边** → 加 `var(--safe-bottom)`；阅读页页脚类信息贴底 → 加 `--ios-corner-lift`。
2. **不要**给 `.rp-shell` / `.reader-page` 直接加 padding 来避让：分页只量
   `.rp-chapter` / `.rp-chapter-big` / `.rp-status` 的 `offsetHeight`，加在容器上会把
   正文顶出页脚。垂直安全区一律加在这三个可测元素上。
3. 不要改网页版源文件里的 `--safe-top` / `--safe-bottom` 定义；iOS 差异只写进
   `sync_page.py` 的 `IOS_UI_CSS`，保持安卓与浏览器行为不变。
4. 改完跑 `python3 sync_page.py`（会自动注入），**不要手改** `Resources/index.html`。
5. 浏览器验证：把 `iOS/Reader/Resources/index.html` 复制到临时文件，在 `</head>` 前
   覆盖模拟变量（桌面浏览器 `env()` 为 0）。**灵动岛机型**（393×852）：
   ```css
   :root{ --safe-top:59px; --safe-bottom:34px; --ios-safe-top:59px;
          --ios-safe-bottom:34px; --ios-corner-lift:14px; }
   ```
   注入脚本会在 `DOMContentLoaded` 读到 59 并挂上 `html.ios-island`，按 393×852 截图检查：
   - 小标题在灵动岛左侧（x 20 ~ 125.5，与岛左缘 133.5 留 8px），垂直与岛居中；
   - 电量 + 时间在灵动岛右侧（右边距 20px），不压岛；
   - 章首页大标题从 y≈67、普通页首行从 y≈71 开始（岛底 48）；
   - 页脚只剩页码 / 进度，仍在大底角弧线内。
   再把 `--ios-safe-top` 改成 `47px` 模拟**刘海机型**：`html.ios-island` 不出现，
   小标题回到 `safe-top` 下方、电量+时间回到页脚左侧（原布局）。
