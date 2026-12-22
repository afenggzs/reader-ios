import UIKit
import WebKit
import UniformTypeIdentifiers

/// 小说阅读器 · iOS 外壳（与 `Android/native_shell/.../MainActivity.java` 一一对应）。
///
/// 不打包任何渲染引擎，界面完全由包内的 `Resources/index.html`
/// （仓库里 `网页版/epub分支/reader-prototype.html` 的副本）绘制，原生这一侧只负责：
///
///  1. 把包内页面映射成 `reader://app/index.html` 交给 WKWebView
///     （[AssetSchemeHandler]；不用 `file://`，否则 IndexedDB 存不住）；
///  2. 沉浸式：阅读页且菜单/目录都没展开时藏状态栏 + 自动淡出 home 指示条，
///     其余时候显示状态栏，图标深浅跟着页面主题底色走；
///  3. 电量：iOS 没有 `navigator.getBattery`，由 `UIDevice` 读出来经注入的垫片喂给页面；
///  4. `<input type="file">` 的文件选择：WKWebView 系统级的 `runOpenPanelWith` 要
///     iOS 18.4+，低版本点了没反应；改成注入 JS 拦截点击 → 原生弹文件选择器 →
///     读成 base64 调 `window.__nativeFile` 回填 input.files 并派发 change；
///  5. 左缘右滑 = 安卓返回键：交给页面自己的分层返回脚本（BACK_JS）；
///  6. 失败兜底：页面加载失败 / 超时会挂一条提示条，绝不白屏。
///
/// 安全区直接吃页面自己的 `env(safe-area-inset-*)`：WKWebView 贴屏幕四边布局，
/// 不额外注入 `--safe-top`（iOS 上这个值始终是准的，和安卓老内核不一样）。
final class ReaderViewController: UIViewController {

    // MARK: - 常量

    /// 返回层级：二级面板 → 目录 → 菜单 → 阅读页（与安卓壳的 BACK_JS 完全一致）。
    /// 阅读页的判定只能看 `#reading.active`：三个 tab 页常驻，靠 translateX 错开。
    private static let backJS = """
    (function(){try{
    var $=function(id){return document.getElementById(id);};
    var sp=$('subPanel');if(sp&&sp.classList.contains('show')){$('subBack').click();return 'ok';}
    var toc=$('toc');if(toc&&toc.classList.contains('show')){$('tocClose').click();return 'ok';}
    var menu=$('menu');if(menu&&menu.classList.contains('show')){$('menuScrim').click();return 'ok';}
    var reading=$('reading');if(reading&&reading.classList.contains('active')){$('menuBack').click();return 'ok';}
    return 'none';
    }catch(e){return 'none';}})();
    """

    // MARK: - 状态

    private var webView: WKWebView!
    private var banner: PaddedLabel?
    private var watchdog: DispatchWorkItem?
    private var pageLoaded = false

    /// 设备安全区（从 UIKit 读数并取所见最大值）：阅读页沉浸后 safeAreaInsets 可能变化，
    /// 只增不减，避免已经被判断成灵动岛的页面又被改回去。
    private var safeTopSeen: CGFloat = 0
    private var safeBottomSeen: CGFloat = 0
    /// 已经写给页面的值；相同就不重复 evaluateJavaScript
    private var appliedTop: Int = -1
    private var appliedBottom: Int = -1

    /// 网页 → 原生桥接通道名，注入脚本和原生注册必须一致
    private static let bridgeName = "reader"

    /// 当前是否处于沉浸态（阅读页、且菜单/目录都没展开），由页面通过 NativeBars 驱动
    private var immersive = false

    /// 页面主题底色（meta[name=theme-color]），用来决定状态栏图标深浅
    private var statusBarStyleNow: UIStatusBarStyle = .darkContent

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        setup()
    }

    deinit {
        watchdog?.cancel()
        NotificationCenter.default.removeObserver(self)
        if let webView = webView {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.bridgeName)
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
        }
        UIDevice.current.isBatteryMonitoringEnabled = false
    }

    // MARK: - 启动

    private func setup() {
        view.backgroundColor = Palette.paper
        overrideUserInterfaceStyle = .light

        // 电量：让 UIDevice 开始上报，变化时通知我们
        UIDevice.current.isBatteryMonitoringEnabled = true
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(batteryChanged(_:)),
                       name: UIDevice.batteryLevelDidChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(batteryChanged(_:)),
                       name: UIDevice.batteryStateDidChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(appBecameActive(_:)),
                       name: UIApplication.didBecomeActiveNotification, object: nil)

        // 配置：自定义 scheme + 持久化存储 + 两段注入脚本
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.setURLSchemeHandler(AssetSchemeHandler(), forURLScheme: AssetSchemeHandler.scheme)

        let ucc = config.userContentController
        let proxy = ScriptMessageProxy()
        proxy.target = self
        ucc.add(proxy, name: Self.bridgeName)
        ucc.addUserScript(WKUserScript(source: BridgeScripts.bridge,
                                       injectionTime: .atDocumentStart,
                                       forMainFrameOnly: true))
        ucc.addUserScript(WKUserScript(source: BridgeScripts.cosmetic,
                                       injectionTime: .atDocumentEnd,
                                       forMainFrameOnly: true))

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.backgroundColor = Palette.paper
        wv.isOpaque = false
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = false
        wv.allowsLinkPreview = false
        if #available(iOS 16.4, *) {
            wv.isInspectable = true   // 有 Mac 时可用 Safari 的「开发」菜单连真机看控制台
        }

        // 页面自己按视口排版、内部滚动容器自己管滚动；这里只把整页的
        // 安全区自动内缩、橡皮筋、缩放都关掉（必须用 .never，否则 env(safe-area-*) 会多缩一层）
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.scrollView.bounces = false
        wv.scrollView.showsVerticalScrollIndicator = false
        wv.scrollView.showsHorizontalScrollIndicator = false
        wv.scrollView.backgroundColor = Palette.paper
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false

        view.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            wv.topAnchor.constraint(equalTo: view.topAnchor),
            wv.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        webView = wv

        // 左缘右滑：iOS 没有系统返回键，用页面已有的 BACK_JS 模拟安卓的返回键
        let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped(_:)))
        edge.edges = .left
        view.addGestureRecognizer(edge)

        loadPage()
    }

    private func loadPage() {
        pageLoaded = false
        appliedTop = -1
        appliedBottom = -1
        startWatchdog()
        webView.load(URLRequest(url: AssetSchemeHandler.entryURL))
    }

    /// 本地页面正常几十毫秒就画完了；6 秒还没 finished 就把线索挂到屏幕上（与安卓壳一致）。
    private func startWatchdog() {
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.pageLoaded else { return }
            self.showBanner("页面 6 秒内没有加载完\nURL：\(AssetSchemeHandler.entryURL.absoluteString)")
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    // MARK: - 状态栏 / home 指示条

    override var prefersStatusBarHidden: Bool { immersive }

    override var preferredStatusBarStyle: UIStatusBarStyle { statusBarStyleNow }

    override var prefersHomeIndicatorAutoHidden: Bool { immersive }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let ins = view.safeAreaInsets
        if ins.top > safeTopSeen { safeTopSeen = ins.top }
        if ins.bottom > safeBottomSeen { safeBottomSeen = ins.bottom }
        // 首帧布局时页面可能还没加载完（pageLoaded=false），didFinish 里会再调一次
        applyPageInsetsIfNeeded()
    }

    /// 把设备安全区从原生直接写给页面（比页面里自己读 env() 稳）：
    /// - 写 `--ios-safe-top` / `--ios-safe-bottom`，页面其余安全区规则都读这两个变量；
    /// - `safe-top ≥ 54`（刘海机最大 47，灵动岛机 59/62/68）时挂 `html.ios-island`，
    ///   启用阅读页顶部两侧「耳朵」布局（小标题在灵动岛左边、电量+时间在右边）。
    /// 页面里的 `<script id="ios-ui-detect">` 只作为浏览器预览 / 无原生壳时的兜底。
    private func applyPageInsetsIfNeeded() {
        guard pageLoaded, let webView = webView, safeTopSeen > 0 else { return }
        let top = Int(safeTopSeen.rounded())
        let bottom = Int(safeBottomSeen.rounded())
        guard top != appliedTop || bottom != appliedBottom else { return }
        appliedTop = top
        appliedBottom = bottom
        let island = top >= 54 ? "true" : "false"
        let js = """
        (function(){
          var d = document.documentElement;
          if (!d) return;
          d.style.setProperty('--ios-safe-top', '\(top)px');
          d.style.setProperty('--ios-safe-bottom', '\(bottom)px');
          d.classList.toggle('ios-island', \(island));
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private func applyImmersive(_ on: Bool) {
        guard on != immersive else { return }
        immersive = on
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    /// 页面换主题时（applyTheme → meta[name=theme-color]）同步状态栏图标深浅：
    /// 浅底纸色用深色字，黑底主题的菜单态用浅色字，避免白字压白底。
    private func applyThemeColor(_ hex: String) {
        guard let color = UIColor(hexString: hex) else { return }
        let style: UIStatusBarStyle = color.relativeLuma < 0.55 ? .lightContent : .darkContent
        guard style != statusBarStyleNow else { return }
        statusBarStyleNow = style
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - 电量

    @objc private func batteryChanged(_ note: Notification) {
        syncBattery()
    }

    @objc private func appBecameActive(_ note: Notification) {
        syncBattery()
    }

    /// 把 UIDevice 的电量喂给页面里的垫片（`window.__nativeBattery`）。
    private func syncBattery() {
        guard pageLoaded, let webView = webView else { return }
        let raw = UIDevice.current.batteryLevel            // -1 = 未知；0...1
        let level = raw < 0 ? -1.0 : min(1.0, max(0.0, Double(raw)))
        let state = UIDevice.current.batteryState
        let charging = (state == .charging || state == .full)
        let js = String(format: "window.__nativeBattery && window.__nativeBattery(%.4f, %@)",
                        level, charging ? "true" : "false")
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - 返回（左缘右滑 → 页面分层返回）

    @objc private func edgeSwiped(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let dx = gesture.translation(in: view).x
        let vx = gesture.velocity(in: view).x
        guard dx > 60 || vx > 500 else { return }
        handleBack()
    }

    /// 让页面自己点自己的返回按钮；返回 'none'（已在书架）时什么都不做 —— iOS 不能主动退出。
    private func handleBack() {
        guard pageLoaded else { return }
        webView.evaluateJavaScript(Self.backJS, completionHandler: nil)
    }

    // MARK: - 网页 → 原生桥接

    /// 由 [ScriptMessageProxy] 转回主线程后调用。
    func handleBridge(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "immersive":
            if let on = body["value"] as? Bool {
                applyImmersive(on)
            }
        case "theme":
            if let color = body["color"] as? String {
                applyThemeColor(color)
            }
        case "pickFile":
            presentFilePicker()
        default:
            break
        }
    }

    // MARK: - 文件选择（页面导入 TXT / EPUB）

    /// 与安卓壳一致：不过滤文件类型（中文 txt 常被标成 octet-stream、epub 常被标成 zip），
    /// 选错了页面会自己提示解析失败。
    private func presentFilePicker() {
        guard presentedViewController == nil else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.item], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        present(picker, animated: true)
    }

    /// 读文件 → base64 → 回填页面的 input.files，然后页面自己的 change 监听照常解析。
    private func sendPickedFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            showBanner("读取文件失败：\(url.lastPathComponent)")
            return
        }
        let name = url.lastPathComponent
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
        let js = "window.__nativeFile && window.__nativeFile(\(jsString(name)), \(jsString(mime)), \"\(data.base64EncodedString())\")"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// 把任意字符串安全地嵌进 JS 源码（返回带双引号的 JSON 字面量）。
    private func jsString(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed]),
              let out = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return out
    }

    // MARK: - 失败兜底（提示条）

    private func showBanner(_ text: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.showBanner(text) }
            return
        }
        let label: PaddedLabel
        if let existing = banner {
            label = existing
        } else {
            let b = PaddedLabel()
            b.translatesAutoresizingMaskIntoConstraints = false
            b.numberOfLines = 0
            b.font = .systemFont(ofSize: 12)
            b.textColor = Palette.bannerInk
            b.backgroundColor = Palette.bannerBg
            b.layer.cornerRadius = 6
            b.clipsToBounds = true
            b.isHidden = true
            view.addSubview(b)
            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
                b.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
                b.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            ])
            banner = b
            label = b
        }
        label.text = text
        label.isHidden = false
        view.bringSubviewToFront(label)
    }

    private func hideBanner() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.hideBanner() }
            return
        }
        banner?.isHidden = true
    }
}

// MARK: - WKNavigationDelegate

extension ReaderViewController: WKNavigationDelegate {

    /// 只放行包内页面，别让阅读器变成浏览器（与安卓壳 shouldOverrideUrlLoading 一致）。
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let ours = (url.scheme == AssetSchemeHandler.scheme && url.host == AssetSchemeHandler.host)
        decisionHandler(ours ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        watchdog?.cancel()
        hideBanner()
        let ins = view.safeAreaInsets
        if ins.top > safeTopSeen { safeTopSeen = ins.top }
        if ins.bottom > safeBottomSeen { safeBottomSeen = ins.bottom }
        applyPageInsetsIfNeeded()
        syncBattery()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showBanner("页面加载失败：\(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        showBanner("页面加载失败：\(error.localizedDescription)\nURL：\(AssetSchemeHandler.entryURL.absoluteString)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // WebContent 进程被系统回收：重载一次。书都在 IndexedDB 里，不会丢。
        showBanner("页面进程被系统回收，正在重新加载…")
        loadPage()
    }
}

// MARK: - UIDocumentPickerDelegate

extension ReaderViewController: UIDocumentPickerDelegate {

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        sendPickedFile(url)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        // 取消：什么都不做，页面 input 保持原样
    }
}

// MARK: - WKUIDelegate（alert / confirm / prompt）

extension ReaderViewController: WKUIDelegate {

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        guard presentedViewController == nil else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        guard presentedViewController == nil else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard presentedViewController == nil else {
            completionHandler(nil)
            return
        }
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { field in field.text = defaultText }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert, animated: true)
    }
}

// MARK: - 辅助类型

/// 弱引用转发：WKUserContentController 会强持有 handler，直接注册 VC 会形成
/// webView → configuration → userContentController → handler → VC → webView 的循环。
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {

    weak var target: ReaderViewController?

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        if Thread.isMainThread {
            target?.handleBridge(message)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.target?.handleBridge(message)
            }
        }
    }
}

/// 带内边距的提示条 label。
private final class PaddedLabel: UILabel {

    private let insets = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right,
                      height: size.height + insets.top + insets.bottom)
    }
}
