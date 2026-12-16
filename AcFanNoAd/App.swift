import SwiftUI
import UIKit
import WebKit

let siteBase = "https://acoop001.5z34o8cy.work"
let siteHostSuffix = "5z34o8cy.work"
let homePath = "/community"
let homePaths: Set<String> = ["/", "/index.html", "/home", "/startpage"]

@main
struct AcFanApp: App {
    var body: some Scene {
        WindowGroup { AcFanScreen() }
    }
}

final class StartupState: ObservableObject {
    @Published var message: String? = "正在启动 AcFan…"
    @Published var failed = false
    @Published var canDismiss = false
    var retry: (() -> Void)?
}

struct AcFanScreen: View {
    @StateObject private var startup = StartupState()

    var body: some View {
        ZStack {
            AcFanWebView(startup: startup)
                .ignoresSafeArea(.container, edges: .bottom)
            if let message = startup.message {
                VStack(spacing: 14) {
                    if !startup.failed { ProgressView() }
                    Text(message).multilineTextAlignment(.center)
                    if startup.failed {
                        Button("重试") { startup.retry?() }
                            .padding(.vertical, 6)
                    }
                    if startup.canDismiss {
                        Button("继续等待网页") {
                            startup.canDismiss = false
                            startup.message = nil
                        }
                    }
                }
                .padding(22)
                .background(Color(UIColor.secondarySystemBackground))
                .cornerRadius(14)
                .padding(28)
            }
        }
    }
}

struct AcFanWebView: UIViewRepresentable {
    let startup: StartupState
    func makeCoordinator() -> Coordinator { Coordinator(startup: startup) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: cfg)
        let coordinator = context.coordinator
        wv.navigationDelegate = coordinator
        wv.uiDelegate = coordinator
        wv.allowsBackForwardNavigationGestures = true
        wv.scrollView.alwaysBounceVertical = true
        let rc = UIRefreshControl()
        rc.addTarget(coordinator, action: #selector(Coordinator.refreshDidBegin(_:)), for: .valueChanged)
        wv.scrollView.refreshControl = rc
        coordinator.webView = wv
        DispatchQueue.main.async { [weak coordinator] in coordinator?.start() }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    weak var webView: WKWebView?
    private let startup: StartupState
    private var rulesInstalled = false
    private var attempt = UUID()
    private var navigation: WKNavigation?
    private var pending = false
    private var didRewrite = false

    init(startup: StartupState) {
        self.startup = startup
        super.init()
        startup.retry = { [weak self] in self?.start() }
    }

    func start(reload: Bool = false) {
        guard let webView else { return }
        navigation = nil
        webView.stopLoading()
        attempt = UUID()
        let current = attempt
        pending = true
        didRewrite = false
        startup.failed = false
        startup.canDismiss = false
        if rulesInstalled {
            load(webView, reload: reload)
            return
        }

        startup.message = "正在准备广告拦截规则…"
        guard let url = Bundle.main.url(forResource: "blockerlist", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            fail("安装包缺少广告拦截规则。")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.attempt == current, self.pending, !self.rulesInstalled else { return }
            self.fail("WebKit 初始化广告拦截规则超时。请重试。")
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "acfan-noad", encodedContentRuleList: json
        ) { [weak self, weak webView] ruleList, error in
            DispatchQueue.main.async {
                guard let self, let webView, self.attempt == current, self.pending else { return }
                guard let ruleList else {
                    let detail = error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "无错误码"
                    self.fail("WebKit 无法启用广告拦截规则（\(detail)）。")
                    return
                }
                webView.configuration.userContentController.add(ruleList)
                self.rulesInstalled = true
                self.load(webView, reload: reload)
            }
        }
    }

    private func load(_ webView: WKWebView, reload: Bool) {
        startup.message = "正在连接原站…"
        let current = attempt
        if reload, webView.url != nil {
            navigation = webView.reload()
        } else if let url = URL(string: siteBase + homePath) {
            navigation = webView.load(URLRequest(url: url))
        }
        guard navigation != nil else {
            fail("WebKit 未能开始加载页面。")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.attempt == current, self.pending else { return }
            self.fail("原站页面加载超时。请重试。")
        }
    }

    private func fail(_ message: String) {
        attempt = UUID()
        navigation = nil
        pending = false
        webView?.stopLoading()
        webView?.scrollView.refreshControl?.endRefreshing()
        startup.failed = true
        startup.canDismiss = false
        startup.message = message
    }

    @objc func refreshDidBegin(_ sender: UIRefreshControl) {
        guard webView != nil else {
            sender.endRefreshing()
            return
        }
        start(reload: true)
    }

    // 只改写同域主页面上用户主动点击的普通首页链接；
    // 不拦截服务器跳转、子框架、表单或带登录参数的链接。
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard rulesInstalled else { decisionHandler(.cancel); return }
        if !didRewrite, action.navigationType == .linkActivated,
           action.targetFrame?.isMainFrame == true, action.request.httpMethod == "GET",
           let url = action.request.url,
           let comp = URLComponents(url: url, resolvingAgainstBaseURL: false),
           comp.scheme?.lowercased() == "https", comp.query == nil, comp.fragment == nil,
           comp.user == nil, comp.password == nil,
           let host = comp.host?.lowercased(),
           (host == siteHostSuffix || host.hasSuffix("." + siteHostSuffix)),
           homePaths.contains(comp.path.isEmpty ? "/" : comp.path),
           let target = URL(string: siteBase + homePath) {
            didRewrite = true
            decisionHandler(.cancel)
            let next = webView.load(URLRequest(url: target))
            if pending { navigation = next }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if pending, response.isForMainFrame,
           let http = response.response as? HTTPURLResponse,
           http.statusCode >= 400 || [204, 205].contains(http.statusCode) {
            decisionHandler(.cancel)
            fail("原站返回 HTTP \(http.statusCode)，页面未加载。")
            return
        }
        decisionHandler(.allow)
    }

    // target=_blank / window.open：不开新窗，就地加载原请求。
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil {
            let next = webView.load(action.request)
            if pending { navigation = next }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish finished: WKNavigation!) {
        guard pending, let finished, finished === navigation else { return }
        pending = false
        navigation = nil
        didRewrite = false
        startup.failed = false
        startup.message = nil
        webView.scrollView.refreshControl?.endRefreshing()
        checkInitialPage(webView, attempt: attempt)
    }

    private func checkInitialPage(_ webView: WKWebView, attempt current: UUID) {
        guard let loadedURL = webView.url,
              loadedURL.host?.lowercased() == URL(string: siteBase)?.host,
              loadedURL.path == homePath else { return }
        // A successful HTTP load may still be an empty SPA shell. Check locally
        // after hydration has had time to run; never read or send page content.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak webView] in
            guard let self, let webView, self.attempt == current,
                  !self.pending, !webView.isLoading, webView.url == loadedURL else { return }
            webView.evaluateJavaScript("""
                (() => {
                    const b = document.body;
                    return !b || (!b.innerText.trim() &&
                        !b.querySelector('img, video, canvas, svg, iframe, input, button'));
                })()
                """) { [weak self, weak webView] result, _ in
                guard let self, let webView, self.attempt == current,
                      !self.pending, !webView.isLoading, webView.url == loadedURL,
                      (result as? Bool) == true else { return }
                self.startup.failed = true
                self.startup.canDismiss = true
                self.startup.message = "原站页面已响应，但暂未显示内容。可以重试。"
            }
        }
    }

    private func handleFailed(_ failed: WKNavigation?, error: Error) {
        guard pending, let failed, failed === navigation else { return }
        let detail = error as NSError
        // 新页面取代旧页面时，WebKit 可能发出取消事件；仍由超时兜底。
        if detail.domain == NSURLErrorDomain && detail.code == NSURLErrorCancelled { return }
        fail("网页加载失败（\(detail.domain) \(detail.code)）。")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation failed: WKNavigation!,
                 withError error: Error) {
        handleFailed(failed, error: error)
    }

    func webView(_ webView: WKWebView, didFail failed: WKNavigation!, withError error: Error) {
        handleFailed(failed, error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail("WebKit 网页进程已退出。请重试。")
    }
}
