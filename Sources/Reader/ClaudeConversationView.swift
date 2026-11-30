import AppKit
import WebKit

/// Claude 패널의 대화 목록. 앱에 넣은 chat.html(marked + KaTeX)을 WKWebView로 띄워 Markdown·수식·표를 그린다.
/// 페이지가 준비되기 전에 온 호출은 모아 두었다가 준비되면 보낸다.
final class ClaudeConversationView: NSView, WKNavigationDelegate, WKScriptMessageHandler {
    /// 답의 (p.N)을 눌렀을 때.
    var onGoToPage: ((Int) -> Void)?

    private var webView: WKWebView!
    private var ready = false
    private var pending: [String] = []

    /// 앱 묶음의 Contents/Resources/ClaudeWeb. 앱 밖(pmcheck)에서는 레포의 Resources/ClaudeWeb.
    static var resourceDirectory: URL {
        if let url = Bundle.main.url(forResource: "ClaudeWeb", withExtension: nil) { return url }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/ClaudeWeb")
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        controller.add(WeakHandler(self), name: "quillo")
        config.userContentController = controller
        webView = WKWebView(frame: bounds, configuration: config)
        webView.navigationDelegate = self
        webView.autoresizingMask = [.width, .height]
        // 패널 바탕이 그대로 보이게 한다.
        webView.setValue(false, forKey: "drawsBackground")
        addSubview(webView)
        let dir = Self.resourceDirectory
        webView.loadFileURL(dir.appendingPathComponent("chat.html"), allowingReadAccessTo: dir)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 전체를 다시 그린다.
    func render(_ messages: [[String: Any]]) {
        call("render", ["messages": messages])
    }

    /// 답이 오는 동안 마지막 답을 갈아 끼운다.
    func stream(_ text: String) {
        call("stream", text)
    }

    func appendUser(_ message: [String: Any]) {
        call("appendUser", message)
    }

    var isReady: Bool { ready }

    /// 미리보기용: 지금 화면을 그림으로.
    func snapshot(_ completion: @escaping (NSImage?) -> Void) {
        webView.takeSnapshot(with: nil) { image, _ in completion(image) }
    }

    private func call(_ function: String, _ argument: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: argument, options: [.fragmentsAllowed]),
              let json = String(data: data, encoding: .utf8) else { return }
        let script = "window.\(function)(\(json))"
        if ready { webView.evaluateJavaScript(script) } else { pending.append(script) }
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            // 같은 그리기가 쌓였으면 마지막 render부터만 보낸다.
            let start = pending.lastIndex { $0.hasPrefix("window.render(") } ?? 0
            for script in pending[start...] { webView.evaluateJavaScript(script) }
            pending = []
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(body["text"] as? String ?? "", forType: .string)
        default:
            break
        }
    }

    // MARK: WKNavigationDelegate

    /// 쪽 링크는 PDF로 가고, 웹 링크는 기본 브라우저로 연다. 그 밖의 이동은 막는다.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url else {
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        if url.scheme == "quillo-page", let page = Int(url.absoluteString.dropFirst("quillo-page:".count)) {
            onGoToPage?(page)
        } else if url.scheme == "http" || url.scheme == "https" {
            NSWorkspace.shared.open(url)
        }
    }
}

/// WKUserContentController가 처리기를 강하게 잡아서 생기는 순환을 끊는다.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
