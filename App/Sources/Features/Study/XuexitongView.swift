import SwiftUI
import WebKit

/// 学习通：以网页方式接入。
///
/// 为什么不做原生协议层：
///  · 上游 Kotlin 有约 9,900 行在学习通私有接口上（作业详情、提交、通知抓取），
///    依赖 `mooc1-api.chaoxing.com` 的未公开参数，服务端一改就全线失效；
///  · 这部分在 iOS 上无法用真机验证，写了也只是「看起来能用」。
///
/// 所以这里只提供一个干净的 WKWebView 容器：登录状态由网站自己维护，
/// 我们不抓包、不注入脚本、不保存任何超星凭据。
struct XuexitongView: View {
    @StateObject private var holder = WebViewHolder()

    private let home = URL(string: "https://i.chaoxing.com")!

    var body: some View {
        VStack(spacing: 0) {
            if holder.isLoading {
                ProgressView()
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            }

            WebViewContainer(webView: holder.webView)

            if holder.loadFailed {
                errorBanner
            }
        }
        .navigationTitle("学习通")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    holder.goBack()
                } label: {
                    Image(systemName: "chevron.backward")
                }
                .disabled(!holder.canGoBack)

                Spacer()

                Button {
                    holder.goForward()
                } label: {
                    Image(systemName: "chevron.forward")
                }
                .disabled(!holder.canGoForward)

                Spacer()

                Button {
                    holder.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task {
            holder.load(home)
        }
    }

    private var errorBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
            Text("页面加载失败，检查网络后重试")
                .font(.footnote)
            Spacer()
            Button("重试") { holder.reload() }
                .font(.footnote)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.thinMaterial)
    }
}

// MARK: - WebView 容器

private struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - 状态持有者

/// WKWebView 的导航状态桥接。
///
/// 用 `ObservableObject` 而不是 `@Observable`：`WKNavigationDelegate` 是 ObjC 协议，
/// 在 NSObject 子类上实现更直接。
final class WebViewHolder: NSObject, ObservableObject {
    @Published var isLoading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loadFailed = false

    let webView: WKWebView

    private var loadedOnce = false

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func load(_ url: URL) {
        guard !loadedOnce else { return }
        loadedOnce = true
        isLoading = true
        loadFailed = false
        webView.load(URLRequest(url: url))
    }

    func reload() {
        loadFailed = false
        isLoading = true
        if webView.url == nil {
            webView.load(URLRequest(url: URL(string: "https://i.chaoxing.com")!))
        } else {
            webView.reload()
        }
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    private func syncState() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }
}

extension WebViewHolder: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        loadFailed = false
        syncState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        syncState()
        // 网页登录成功后把 Cookie 复制到 HTTPCookieStorage，
        // 座位/作业这些用 URLSession 的接口才拿得到登录态。
        Task { @MainActor in
            await XuexitongCookieBridge.syncFromWebView()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        loadFailed = true
        syncState()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        isLoading = false
        loadFailed = true
        syncState()
    }
}
