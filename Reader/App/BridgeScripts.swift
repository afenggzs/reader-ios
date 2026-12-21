import Foundation

/// 注入到页面里的两段脚本。页面本身不认 iOS，全靠这两段把「原生能力」接上，
/// 所以网页版（`网页版/epub分支/reader-prototype.html`）一行都不用为 iOS 改。
enum BridgeScripts {

    /// 文档开头注入：`window.NativeBars` 桥 + `navigator.getBattery` 垫片。
    ///
    /// - 页面只认 `window.NativeBars.setImmersive(bool)`（见页面末尾「系统状态栏联动」），
    ///   这里把它转发成 `webkit.messageHandlers.reader` 消息，交给原生藏/显状态栏。
    /// - iOS 的 Safari / WKWebView 都没有 `navigator.getBattery`，页面电量会永远是「未知」。
    ///   这里造一个接口兼容的 battery 对象，原生用 `UIDevice` 读到电量后调
    ///   `window.__nativeBattery(level, charging)` 填进来，页面注册的
    ///   `levelchange` / `chargingchange` 监听器都能收到。
    static let bridge = #"""
    (function () {
      // 1) 状态栏联动
      window.NativeBars = {
        setImmersive: function (on) {
          try {
            window.webkit.messageHandlers.reader.postMessage({ type: "immersive", value: !!on });
          } catch (e) {}
        }
      };

      // 2) 电量垫片
      var state = { level: -1, charging: false };
      var listeners = { levelchange: [], chargingchange: [] };

      function fire(type) {
        var ev = { type: type, target: battery };
        try {
          var h = battery["on" + type];
          if (typeof h === "function") h.call(battery, ev);
        } catch (e) {}
        var arr = listeners[type] || [];
        for (var i = 0; i < arr.length; i++) {
          try { arr[i].call(battery, ev); } catch (e2) {}
        }
      }

      var battery = {
        get level() { return state.level; },
        get charging() { return state.charging; },
        get chargingTime() { return state.charging ? 0 : Infinity; },
        get dischargingTime() { return state.charging ? Infinity : 0; },
        get onlevelchange() { return this.__onlevel || null; },
        set onlevelchange(fn) { this.__onlevel = typeof fn === "function" ? fn : null; },
        get onchargingchange() { return this.__oncharging || null; },
        set onchargingchange(fn) { this.__oncharging = typeof fn === "function" ? fn : null; },
        addEventListener: function (type, fn) {
          if (!listeners[type]) listeners[type] = [];
          if (typeof fn === "function" && listeners[type].indexOf(fn) < 0) listeners[type].push(fn);
        },
        removeEventListener: function (type, fn) {
          var arr = listeners[type];
          if (!arr) return;
          var i = arr.indexOf(fn);
          if (i >= 0) arr.splice(i, 1);
        },
        dispatchEvent: function (ev) {
          if (ev && ev.type) fire(ev.type);
          return true;
        }
      };

      window.__nativeBattery = function (level, charging) {
        var lv = (typeof level === "number" && isFinite(level) && level >= 0)
          ? Math.min(1, Math.max(0, level)) : -1;
        var ch = !!charging;
        var levelChanged = state.level !== lv;
        var chargingChanged = state.charging !== ch;
        state.level = lv;
        state.charging = ch;
        if (chargingChanged) fire("chargingchange");
        if (levelChanged) fire("levelchange");
      };

      try {
        Object.defineProperty(navigator, "getBattery", {
          configurable: true,
          value: function () { return Promise.resolve(battery); }
        });
      } catch (e) {}
    })();
    """#

    /// 文档末尾注入：去长按选字/放大 + 盯住主题底色（状态栏图标深浅）。
    static let cosmetic = #"""
    (function () {
      // 长按不弹「复制 / 分享 / 全选」：书架长按 500ms 是删除，跟系统选字抢同一个手势
      var css = "*:not(input):not(textarea){-webkit-touch-callout:none !important;"
              + "-webkit-user-select:none !important;-webkit-user-drag:none !important;}";
      var style = document.createElement("style");
      style.type = "text/css";
      try {
        style.appendChild(document.createTextNode(css));
        (document.head || document.documentElement).appendChild(style);
      } catch (e) {}

      // 页面按屏宽排版，禁掉双指/双击放大
      try {
        var vp = document.querySelector('meta[name="viewport"]');
        if (vp) vp.setAttribute("content",
          "width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover");
      } catch (e) {}

      // 主题底色变化（applyTheme → syncThemeColor 改 meta）→ 告诉原生状态栏用深字还是浅字
      function postTheme() {
        try {
          var m = document.querySelector('meta[name="theme-color"]');
          window.webkit.messageHandlers.reader.postMessage({
            type: "theme",
            color: (m && m.getAttribute("content")) || ""
          });
        } catch (e) {}
      }
      try {
        var meta = document.querySelector('meta[name="theme-color"]');
        if (meta) {
          new MutationObserver(postTheme).observe(meta, {
            attributes: true,
            attributeFilter: ["content"]
          });
        }
      } catch (e) {}
      postTheme();

      // 3) <input type=file>：WKWebView 的 runOpenPanelWith 要 iOS 18.4+ 才有，
      //    低版本点了完全没反应。统一在 JS 层拦截点击 → 原生弹文件选择器 →
      //    选完由原生调 window.__nativeFile 回填 input.files 并派发 change。
      function findFileInput(node) {
        while (node && node !== document) {
          if (node.tagName === "INPUT" && String(node.type || "").toLowerCase() === "file") return node;
          node = node.parentNode;
        }
        return null;
      }
      document.addEventListener("click", function (ev) {
        var input = findFileInput(ev.target);
        if (!input) return;
        ev.preventDefault();
        ev.stopPropagation();
        try {
          window.webkit.messageHandlers.reader.postMessage({
            type: "pickFile",
            accept: input.accept || "",
            multiple: !!input.multiple
          });
        } catch (e) {}
      }, true);

      window.__nativeFile = function (name, mime, base64) {
        try {
          var input = document.getElementById("fileInput")
            || document.querySelector('input[type="file"]');
          if (!input) return false;
          var bin = atob(base64 || "");
          var len = bin.length;
          var u8 = new Uint8Array(len);
          for (var i = 0; i < len; i++) u8[i] = bin.charCodeAt(i);
          var file = new File([u8], name || "book.txt", { type: mime || "" });
          try {
            var dt = new DataTransfer();
            dt.items.add(file);
            input.files = dt.files;
          } catch (e2) {
            Object.defineProperty(input, "files", { value: [file], configurable: true });
          }
          input.dispatchEvent(new Event("change", { bubbles: true }));
          return true;
        } catch (e) {
          return false;
        }
      };
    })();
    """#
}
