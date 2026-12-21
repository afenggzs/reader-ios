import Foundation
import WebKit

/// 把 `reader://app/...` 映射到 App 包里的 `Resources/`。
///
/// 为什么不直接 `loadFileURL`：`file://` 下的页面 origin 是 opaque，
/// IndexedDB / localStorage 会抛 SecurityError（正文、进度、书架全存不住）。
/// 自定义 scheme 有稳定的 origin，IndexedDB 能正常持久化，也顺带绕开了 ATS。
/// 页面是单文件自包含（背景图 base64 内联），所以这里只服务 index.html 一个文件。
final class AssetSchemeHandler: NSObject, WKURLSchemeHandler {

    static let scheme = "reader"
    static let host = "app"
    static let entryURL = URL(string: "\(scheme)://\(host)/index.html")!

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(NSError(domain: NSURLErrorDomain,
                                                   code: NSURLErrorBadURL))
            return
        }

        let path = url.path.isEmpty ? "/" : url.path
        guard path == "/" || path == "/index.html" else {
            respond(urlSchemeTask, url: url, mime: "text/plain", data: Data("not found".utf8))
            return
        }
        guard let file = Bundle.main.url(forResource: "index", withExtension: "html"),
              let data = try? Data(contentsOf: file) else {
            respond(urlSchemeTask, url: url, mime: "text/plain", data: Data("missing index.html".utf8))
            return
        }
        respond(urlSchemeTask, url: url, mime: "text/html", data: data)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // 全部同步返回，没有需要取消的在途任务
    }

    private func respond(_ task: WKURLSchemeTask, url: URL, mime: String, data: Data) {
        let response = URLResponse(url: url,
                                   mimeType: mime,
                                   expectedContentLength: data.count,
                                   textEncodingName: "utf-8")
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}
