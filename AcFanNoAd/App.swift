import SwiftUI
import WebKit

// ─────────────────────────────────────────────────────────────
// AcFan 净版 —— WKWebView 壳 + WKContentRuleList 内置广告拦截
// 打开即 /community 帖子页；广告请求在 WebKit 网络层被掐断，
// 不依赖任何外部代理 / Cloudflare / 电脑常开。
// 站点换域名时改这两行即可。
// ─────────────────────────────────────────────────────────────
let siteBase = "https://acoop001.5z34o8cy.work"
let siteHostSuffix = "5z34o8cy.work"
let homePath = "/community"
let homePaths: Set<String> = ["/", "/index.html", "/home", "/startpage"]

@main
struct AcFanApp: App {
    var body: some Scene {
        WindowGroup {
            AcFanScreen()
        }
    }
}

struct AcFanScreen: View {
    var body: some View {
        AcFanWebView()
            .ignoresSafeArea(.container, edges: .bottom)
    }
}

struct AcFanWebView: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        context.coordinator.webView = wv
        wv.allowsBackForwardNavigationGestures = true

        // 下拉刷新
        let rc = UIRefreshControl()
        rc.addTarget(context.coordinator,
                     action: #selector(Coordinator.refreshDidBegin(_:)),
                     for: .valueChanged)
        wv.scrollView.refreshControl = rc

        let start: () -> Void = {
            wv.load(URLRequest(url: URL(string: siteBase + homePath)!))
        }

        // 内置广告拦截：编译 blockerlist.json 并挂到 WKWebView。
        // 规则编译完成后再加载首屏，避免首次请求抢在规则生效前发出。
        if let url = Bundle.main.url(forResource: "blockerlist", withExtension: "json"),
           let json = try? String(contentsOf: url, encoding: .utf8) {
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "acfan-noad",
                encodedContentRuleList: json
            ) { ruleList, _ in
                DispatchQueue.main.async {
                    if let ruleList = ruleList {
                        wv.configuration.userContentController.add(ruleList)
                    }
                    start()
                }
            }
        } else {
            start()
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    weak var webView: WKWebView?

    @objc func refreshDidBegin(_ sender: UIRefreshControl) {
        guard let webView else {
            sender.endRefreshing()
            return
        }
        if webView.url == nil {
            webView.load(URLRequest(url: URL(string: siteBase + homePath)!))
        } else {
            webView.reload()
        }
    }

    // 首页 / 启动页广告页 → 原地重定向到帖子列表
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url,
           let comp = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let host = (comp.host ?? "").lowercased()
            if host.hasSuffix(siteHostSuffix) && homePaths.contains(comp.path) {
                decisionHandler(.cancel)
                if let target = URL(string: siteBase + homePath) {
                    webView.load(URLRequest(url: target))
                }
                return
            }
        }
        decisionHandler(.allow)
    }

    // target=_blank / window.open：不开新窗，就地加载
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!,
                 withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
    }
}
