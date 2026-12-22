# iOS 壳（WKWebView）

把 `网页版/epub分支/reader-prototype.html`（与安卓交付版同一份页面）套进一个纯原生
Swift 壳里。**网页版源文件一行都不用改**；原生只做页面做不到的那几件事，iOS 的
灵动岛 / 大 R 角 / home 指示条安全区由 `sync_page.py` 在同步时自动追加样式与识别脚本
（灵动岛机型还会把章节小标题、电量+时间分别放进灵动岛左右两侧的空位，
方案见 [`UI_SPEC.md`](UI_SPEC.md)）。

目标安装方式是 **LiveContainer**（免费 Apple ID 侧载容器）：壳编出未签名 ipa 直接扔进去，
不需要为阅读器单独签名，也不占免费账号的 3 个 App 名额；只有 LiveContainer 本体需要 7 天续签。

> 本文件夹同时是独立公开仓库 `afenggzs/reader-ios` 的仓库根目录（在工作区里位于
> `E:\workbuddy\works\reader\iOS`）。推上去后 GitHub Actions 在 `macos-15` 上自动编出未签名 ipa。

## 目录结构

```
iOS/
├── project.yml               XcodeGen 工程描述（xcodegen generate → Reader.xcodeproj）
├── UI_SPEC.md                iOS 界面设计方案（安全区 / 灵动岛 / 大 R 角规则）
├── sync_page.py              同步网页版 → 壳内 index.html，并自动注入 iOS 界面适配 CSS
├── build-unsigned-ipa.sh     macOS 上一条命令编出未签名 ipa（LiveContainer / Sideloadly 用）
├── Reader/
│   ├── App/
│   │   ├── AppDelegate.swift
│   │   ├── SceneDelegate.swift           建窗口，强制浅色（页面自带四套配色）
│   │   ├── ReaderViewController.swift    壳的主体：WKWebView、沉浸状态栏、电量、文件选择、返回
│   │   ├── SchemeHandler.swift           reader://app/ → 包内 Resources/（不用 file://）
│   │   ├── BridgeScripts.swift           注入脚本：NativeBars 桥 + navigator.getBattery 垫片
│   │   └── Support.swift                 颜色常量 + hex 解析 + 亮度
│   ├── Info.plist
│   └── Resources/
│       ├── index.html        页面副本（= 网页版页面 + sync_page.py 注入的 iOS 适配样式）
│       └── Assets.xcassets/  AppIcon（1024 单尺寸）+ LaunchPaper 启动底色
├── .github/workflows/ios.yml GitHub Actions：push main 自动编未签名 ipa 并上传 artifact
└── .gitignore
```

## 壳与页面的契约（以及 iOS 这边怎么接）

网页版源文件只认两个标准入口，折旧全靠注入脚本（`BridgeScripts.swift`），不改页面源码；
唯一例外是 iOS 副本的 `<style id="ios-ui">` 安全区适配，由 `sync_page.py` 自动追加：

| 页面里的写法 | iOS 侧的接法 |
|---|---|
| `window.NativeBars.setImmersive(bool)` | 注入 `window.NativeBars`，转发成 `webkit.messageHandlers.reader` 消息 → `ReaderViewController.applyImmersive` 藏/显状态栏（`prefersStatusBarHidden`）并自动淡出 home 指示条（`prefersHomeIndicatorAutoHidden`） |
| `navigator.getBattery()` + `levelchange` / `chargingchange` | 注入一个接口兼容的 battery 对象；原生开 `UIDevice.isBatteryMonitoringEnabled`，读 `batteryLevel` / `batteryState` 后调 `window.__nativeBattery(level, charging)`，事件照常触发，页脚电池和闪电都按真机数据画 |
| `alert(...)`（导入异常时） | 实现 `WKUIDelegate.runJavaScriptAlertPanel…`（不实现的话页面弹窗会静默失效），confirm / prompt 一并实现 |
| `<input type=file accept=".txt,.epub">` | 系统级 `runOpenPanelWith` **要 iOS 18.4+**，部署目标是 15.0，所以不用它：文档末尾注入脚本在捕获阶段拦掉 `input[type=file]` 的 `click`（含 `<label>` 触发的合成点击），发 `{type:"pickFile"}` 给原生 → `UIDocumentPickerViewController(asCopy: true)`，不按类型过滤（中文 txt/epub 的 MIME 不可靠，选错由页面提示）→ 读成 base64 调 `window.__nativeFile(name, mime, b64)` 回填 `input.files` 并派发 `change`，页面原有的导入逻辑原样跑 |
| `meta[name=theme-color]`（applyTheme 时更新） | 注入 `MutationObserver` 回传底色，原生按亮度切状态栏深/浅色字（黑底主题的菜单态也是浅色字） |
| `--safe-top` / `--safe-bottom` = `env(safe-area-inset-*)` | 不注入：WKWebView 贴四边全屏 + `contentInsetAdjustmentBehavior = .never`，iOS 上 `env()` 就是真值。`sync_page.py` 另外注入 `--ios-safe-top` / `--ios-safe-bottom` / `--ios-corner-lift`；原生在页面加载完成后按 UIKit `safeAreaInsets` 写入这两个值，并在 `safe-top ≥ 54px` 时给 `<html>` 挂 `ios-island`（页面 `ios-ui-detect` 只是兜底）：灵动岛机型把章节小标题放进灵动岛左耳、本机电量+时间放进右耳；刘海机型仍是小标题在刘海下方、电量+时间在页脚；页脚/底栏/面板/目录再避大 R 角与 home 指示条；规则与检查清单见 `UI_SPEC.md` |
| 返回键（安卓） | iOS 没有系统返回键：**从屏幕左缘向右滑**触发同一段 `BACK_JS`（二级面板 → 目录 → 菜单 → 阅读页 → 已在书架则无动作）；页面自己的返回按钮照常可用 |

### 和安卓 `MainActivity.java` 的对应

| 安卓 | iOS |
|---|---|
| `WebViewAssetLoader` → `https://appassets.androidplatform.net/assets/index.html` | `WKURLSchemeHandler` → `reader://app/index.html`（都是稳定 origin，IndexedDB 可用；`file://` 会因 opaque origin 存不住书） |
| `addJavascriptInterface(BarsBridge, "NativeBars")` | 文档开头注入 `window.NativeBars` + 消息通道 |
| `setOnLongClickListener { true }` 屏蔽选字菜单 | 注入 CSS 关掉 `-webkit-touch-callout` / `-webkit-user-select`（input/textarea 除外） |
| `onShowFileChooser` + `ACTION_GET_CONTENT */*` | JS 拦截 `input[type=file]` 点击 + `UIDocumentPickerViewController(forOpeningContentTypes: [.item])`（原因同上：iOS 15–18.3 没有 `runOpenPanelWith`） |
| `evaluateJavascript(BACK_JS)` | 同一条 `BACK_JS`，由左缘滑动触发 |
| 沉浸式 `WindowInsetsController.hide(systemBars)` | `prefersStatusBarHidden` + `prefersHomeIndicatorAutoHidden` |
| `setAlgorithmicDarkeningAllowed(false)` / `textZoom=100` | 窗口 `overrideUserInterfaceStyle = .light`、`UIUserInterfaceStyle=Light`；viewport 注入 `maximum-scale=1, user-scalable=no` + 关掉 scrollView 的 pinch |
| 出错挂 `TextView` 提示条 / 6 秒 watchdog | `PaddedLabel` 提示条，同样 6 秒没 `didFinish` 就提示；WebContent 进程被回收时自动重载 |
| `text="页面加载失败…"` | `didFail` / `didFailProvisionalNavigation` 展示 `error.localizedDescription` |

## 构建

### 前置（macOS 或 CI 的 macOS runner）

- Xcode 15 及以上（工程用 XcodeGen 生成，无手写 `.xcodeproj`）
- `brew install xcodegen`

### 本地 Xcode（debug 真机 / 出 Development ipa）

```bash
cd iOS
python3 sync_page.py        # 如果改过网页版
xcodegen generate
open Reader.xcodeproj
```

在 Xcode 里：Signing & Capabilities 勾 **Automatically manage signing**，Team 选你的
**Personal Team**；iPhone 连上后选设备按 ⌘R。第一次要开手机「开发者模式」并信任描述文件。
想拿 ipa：`Product → Archive`，再从 `.xcarchive/Products/Applications/Reader.app`
手动 `zip` 成 `Payload/Reader.app` → `.ipa`（免费账号在 Organizer 里通常导不出分发版）。

> 装进 LiveContainer 的话根本不用签：直接喂未签名 ipa。

### 未签名 ipa（给 LiveContainer / Sideloadly）

```bash
cd iOS          # 在独立仓库里就是仓库根目录
bash build-unsigned-ipa.sh
# → build/ipa/Reader-unsigned.ipa
```

脚本内部就是：

```bash
xcodegen generate
xcodebuild -project Reader.xcodeproj -scheme Reader -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
# 把 build/Build/Products/Release-iphoneos/Reader.app 放进 Payload/ 再 zip
```

### 云上构建（GitHub Actions，Windows 上也能用）

仓库自带 `.github/workflows/ios.yml`：**push 到 `main`** 或在 Actions 页面点
**Run workflow** 即可。流程：checkout → 打印 Xcode 版本 → 缺就 `brew install xcodegen`
→ `bash build-unsigned-ipa.sh` → 上传 artifact `Reader-unsigned-ipa`（保留 90 天）。
公开仓库的 `macos-15` runner 免费，不需要任何 Secrets / 证书。

下载：仓库 **Actions** → 点最新一次「iOS unsigned ipa」→ 页面底部 **Artifacts** →
`Reader-unsigned-ipa.zip`，解压得 `Reader-unsigned.ipa`。
下载 artifact 要登录 GitHub；链接过期后重新 push 或手动 dispatch 一次即可。
仓库里没有 `网页版/`，`sync_page.py` 找不到源页面属正常——页面已随仓库提交，
要换页面就本地跑完 `sync_page.py` 再提交 `Reader/Resources/index.html`。

### 装进 LiveContainer

1. 先把 LiveContainer 本体装好（Sideloadly + 免费 Apple ID，或用 SideStore/TrollStore）。
2. 打开 LiveContainer → 安装 → 选 `Reader-unsigned.ipa`（或从文件/URL 导入）。
3. 启动「阅读」。数据（IndexedDB 里的书、进度、设置）存在 LiveContainer 给这个虚拟 App 划的容器里：
   - 续签 LiveContainer 本体、覆盖更新 Reader ipa 一般不丢数据；
   - **删除 LiveContainer 或删除里面的阅读器 = 数据全没**（页面目前还没有导出/导入备份功能）。

LiveContainer 兼容性要点（代码里已经注意）：

- 纯单 App，没有 extension / widget（LiveContainer 不支持扩展）；
- 不申请任何特殊 entitlement（无推送、无 App Group、无 keychain group）；
- 竖屏在代码里锁死（`supportedInterfaceOrientations` + Info.plist），不只靠 plist；
- 不需要 JIT：WKWebView 的 JS 在独立 WebContent 进程里跑，不依赖 App 的 JIT 权限；
- 最低 iOS 15.0，具体能不能装取决于你手机上 LiveContainer 支持的版本。

## 改页面之后

页面是唯一要同步的文件（壳里没有第二份逻辑）：

```bash
python3 sync_page.py
# 同步 = 整份拷贝 网页版/epub分支/reader-prototype.html
#      + 在 </head> 前注入 <style id="ios-ui"> + <script id="ios-ui-detect">
#        （灵动岛左右耳布局 / 大 R 角 / 安全区，规则见 UI_SPEC.md）
```

**不要**直接 `cp` 覆盖 `Resources/index.html`（会丢掉 iOS 安全区适配）；也不用手改
`Resources/index.html`，改 `sync_page.py` 里的 `IOS_UI_CSS` 后重跑即可。

当前 `Resources/index.html` 的 md5 是 `689d9ada3fae46e3a03c2ca0513e62ca`
（1,262,252 字节）：内容 = `网页版/epub分支/reader-prototype.html`（md5 `965581bb…`）
+ `sync_page.py` 自动注入的 iOS 适配样式与识别脚本。网页版源文件本身未被改动。

## 真机验一遍这几项

1. 书架 → 阅读页：状态栏消失、底部 home 指示条淡出；打开菜单/目录/返回书架后恢复；
2. 电量 + 时间：灵动岛机型显示在灵动岛**右侧**顶部，刘海机型留在页脚左侧；显示实际百分比，
   插/拔充电线闪电图标实时切换；模拟器上电量为「未知」属正常；
3. 导入 `.txt` / `.epub`：点「导入」能弹系统文件选择器，选完能解析；
4. 书架长按卡片：能触发删除计时，不弹系统选字菜单；
5. 从屏幕左缘向右滑：按 二级面板 → 目录 → 菜单 → 阅读页 → 书架 逐层退；
6. 目录、书架、菜单里的列表能正常滚动（若发现不能滚，先检查 `scrollView` 配置有没有被改动）；
7. 切到「黑」主题后打开菜单：状态栏图标变浅色；
8. LiveContainer 里杀掉重开：书架和阅读进度还在；覆盖更新 ipa 后也还在；
9. **iOS 安全区**：灵动岛机型上，章节小标题在灵动岛左侧、长标题省略不压岛，电量+时间在
   灵动岛右侧；章首页大标题和普通页正文都从灵动岛下方开始；刘海机型仍是小标题在刘海下方、
   电量+时间在页脚左侧；页脚页码/进度在屏幕底角圆弧内（不缺角）；菜单底栏、二级面板、目录
   最后一条都在 home 指示条上方；书架页的标题/搜索按钮/底栏三键也都在圆角内。

## 已知限制

- **状态栏**：iOS 只能隐藏状态栏，动态岛/刘海区域物理存在；home 指示条只能「自动淡出」不能彻底消失。
- **电量**：通过 `UIDevice` 桥接，模拟器恒为未知；首次取值为 -1（空电池），拿到读数后刷新。
- **退出 App**：iOS 不允许程序自己退出；左缘右滑在书架层是空操作，回桌面靠系统手势。
- **没有浏览器调试**：Windows 上看不到 WKWebView；真机调试需要 Mac + Safari「开发」菜单（`isInspectable = true` 已开）。
- **图标**：`icon-1024.png` 是用 `resources/bg.jpg` 纸纹 + 书本剪影脚本生成的临时图标（1024×1024，无 alpha），要换直接替换该文件。
- **导入大文件**：页面 ↔ 原生的文件回填走 base64 字符串（`evaluateJavaScript`），几 MB 的 epub/txt 没问题，几十 MB 以上会明显变慢、吃内存；正常网文体量不受影响。
- **页面导出/导入备份**还没做，LiveContainer 用户建议下一步补上（删容器会丢书与进度）。
- Bundle ID `com.novelreader.reader` 装上后不要再改：改了会被系统当成另一个 App，原来的 IndexedDB 数据接不上。
