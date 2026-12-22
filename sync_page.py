#!/usr/bin/env python3
"""把「网页版/epub分支/reader-prototype.html」同步成 iOS 壳的 Resources/index.html。

同步 = 整份拷贝 + 追加 iOS 界面适配（灵动岛 / 大 R 角 / home 指示条安全区）。
网页版源文件保持原样（安卓与浏览器共用），iOS 的差异全部收在下面的 IOS_UI_CSS / IOS_UI_DETECT 里，
方案说明见同目录 UI_SPEC.md。以后改完网页版跑一次本脚本，适配会自动带上。

用法（在 iOS 目录下）：python3 sync_page.py
"""
from pathlib import Path
import hashlib
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SRC = ROOT / "网页版" / "epub分支" / "reader-prototype.html"
DST = HERE / "Reader" / "Resources" / "index.html"

MARK = "<!-- ios-ui-patch: 由 sync_page.py 注入，勿手改 Resources/index.html -->"

# iOS 界面适配（只作用于 iOS 壳里的副本，网页版 / 安卓不加载这段）。
# 细节与推导见同目录 UI_SPEC.md。
IOS_UI_CSS = """<style id="ios-ui">
/* ===== iOS 安全区 / 大 R 角适配 ===== */
:root{
  --ios-safe-top: env(safe-area-inset-top, 0px);
  --ios-safe-bottom: env(safe-area-inset-bottom, 0px);
  /* 大 R 角：屏幕底角是圆弧，贴近下沿的页脚文字会缺角。
     带 home 指示条的手机 safe-bottom 为 34px，这里再抬 14px（文字下沿距屏底 20px），
     左右 23px 处就落在圆角弧线以内；没有 home 指示条的机型（safe-bottom=0）不抬。 */
  --ios-corner-lift: max(0px, calc(var(--ios-safe-bottom) - 20px));
}
/* 阅读页：左上章节小标题 + 正文顶边让出灵动岛/刘海。
   高度算进 .rp-chapter 本身：分页用 offsetHeight 量它，会自动少排对应行数，不用改 JS。 */
.rp-chapter{
  height: calc(32px + var(--ios-safe-top));
  padding-top: calc(6px + var(--ios-safe-top));
}
/* 阅读页页脚：整体抬离底边，页码 .mid 同步抬，保持三栏同一基线。 */
.rp-status{
  height: calc(24px + var(--ios-corner-lift));
  padding-bottom: calc(6px + var(--ios-corner-lift));
}
.rp-status .mid{ bottom: calc(6px + var(--ios-corner-lift)); }
/* 菜单底栏 / 二级面板：让出 home 指示条，别贴到屏幕底角。 */
#menu .bottom-panel{ padding-bottom: calc(14px + var(--ios-safe-bottom)); }
.sub-panel{ padding-bottom: calc(14px + var(--ios-safe-bottom)); }
/* 目录列表：最后一条能滚到 home 指示条上方。 */
#toc .toc-list{ padding-bottom: calc(20px + var(--ios-safe-bottom)); }

/* ===== 灵动岛机型：顶部两侧「耳朵」利用起来 =====
   阅读页沉浸后系统状态栏隐藏，灵动岛左右两块顶部空间空着：
   左耳放章节小标题（与正文左缘对齐），右耳放本机电量 + 时间（距屏幕右缘 20px）。
   灵动岛固定 126px 宽、水平居中，左缘 = 50% - 63px，两侧各再留 8px 空隙 → 文字最多到 50% - 71px。
   只对灵动岛机型生效（ios-island 由注入脚本按 safe-top ≥ 54px 判断）；刘海机型保持原布局。 */
html.ios-island .rp-shell{ position:relative; }
/* 页脚改为非定位：.r-batt 相对整页绝对定位到右上角；.mid 的 left:50% 改为以 .rp-shell 为基准，
   页脚本来就占满整宽、贴页底，所以水平居中与原来完全等价 */
html.ios-island .rp-status{ position:static; }
/* 小标题移进安全区顶部一带（与灵动岛垂直居中），不再占下面的正文空间；
   高度只留到 safe-top + 6px，章首页大标题 / 正文从灵动岛下方开始 */
html.ios-island .rp-chapter{
  display:block;
  width:calc(50% - 71px);
  height:calc(var(--ios-safe-top) + 6px);
  padding:0 0 0 var(--rp-pad-x, 20px);
  line-height:var(--ios-safe-top);
}
/* 电量 + 时间：从页脚搬到灵动岛右侧，和岛垂直居中 */
html.ios-island .rp-status .r-batt{
  position:absolute;
  top:0;
  right:20px;
  height:var(--ios-safe-top);
}
</style>"""

# 灵动岛识别兜底：iOS 原生壳会在 didFinish 里按 UIKit 的 safeAreaInsets 写
# --ios-safe-top / --ios-safe-bottom 并直接挂 html.ios-island（见 ReaderViewController.swift）。
# 这段只用于浏览器预览、或原生注入没跑到时：刘海机 safe-top 最大 47px，灵动岛机 59/62/68px，
# ≥54 判定为灵动岛。只加不减：量到 0 时不能把原生已经挂上的 class 撤掉。
IOS_UI_DETECT = """<script id="ios-ui-detect">
(function(){
  function topInset(){
    var v = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--ios-safe-top"));
    if(v > 0) return v;
    // WebKit 的自定义属性这里可能拿到未解析的 env()：用真实样式规则量一次
    var st = document.createElement("style");
    st.textContent = "#ios-inset-probe{position:fixed;left:0;top:0;width:1px;height:env(safe-area-inset-top,0px);visibility:hidden;pointer-events:none}";
    (document.head || document.documentElement).appendChild(st);
    var d = document.createElement("div");
    d.id = "ios-inset-probe";
    (document.body || document.documentElement).appendChild(d);
    var h = d.getBoundingClientRect().height || 0;
    d.parentNode.removeChild(d);
    st.parentNode.removeChild(st);
    return h;
  }
  function apply(){
    if(topInset() >= 54) document.documentElement.classList.add("ios-island");
  }
  apply();
  if(document.readyState === "loading") document.addEventListener("DOMContentLoaded", apply);
})();
</script>"""


def md5(path: Path) -> str:
    return hashlib.md5(path.read_bytes()).hexdigest()


def build_ios_html(src: str) -> str:
    """网页版 HTML → iOS 副本：在 </head> 前注入 IOS_UI_CSS + IOS_UI_DETECT（幂等）。"""
    if MARK in src:
        return src
    if "</head>" not in src:
        raise ValueError("源页面里找不到 </head>")
    return src.replace("</head>", MARK + "\n" + IOS_UI_CSS + "\n" + IOS_UI_DETECT + "\n</head>", 1)


def main() -> int:
    if not SRC.exists():
        print(f"找不到源页面：{SRC}", file=sys.stderr)
        print("（这个脚本假设 iOS/ 与 网页版/ 平级；如果只拿走了 iOS 文件夹，"
              "改 sync_page.py 里的 IOS_UI_CSS 后直接重写 Resources/index.html 即可）",
              file=sys.stderr)
        return 1
    DST.parent.mkdir(parents=True, exist_ok=True)
    src = SRC.read_text(encoding="utf-8")
    out = build_ios_html(src)
    # newline="\n"：固定 LF，避免 Windows 换行符混进包内页面
    with DST.open("w", encoding="utf-8", newline="\n") as f:
        f.write(out)
    print(f"同步完成：{DST}")
    print(f"  md5 = {md5(DST)}  ({DST.stat().st_size:,} 字节，含 iOS 安全区适配)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
