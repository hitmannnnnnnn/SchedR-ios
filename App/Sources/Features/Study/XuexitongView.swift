import SwiftUI
import WebKit

/// 学习通：以网页方式接入。
///
/// ## 为什么不做原生协议层（先纠正一个说法）
///
/// 不是因为「需要校园网」—— 学习通是公网服务，跟校园网无关。真实原因是三条：
///
/// 1. **依赖未公开接口 + HTML 正则抽取**
///    上游在这块有 4,562 行数据层：`WorkDetail`(712)、`WorkSubmitter`(536)、
///    `NoticeExtract`(439) 全都在抓 `mooc1-api.chaoxing.com/examApi/intoexamorwork`、
///    `/upload-ans`、`/mooc-ans/api/work` 这些 **App 端私有接口**，或者直接对
///    页面 HTML 做正则。超星一改参数或改版，全线失效。
///
/// 2. **我无法验证**
///    要真实学习通账号（手机号 + 密码，可能还有滑块）。没有账号就只能照着代码
///    猜解析规则 —— 而猜出来的解析恰恰是最容易「看起来对、实际错」的那种。
///
/// 3. **写操作有副作用**
///    `WorkSubmitter` 是**提交作业**。做错了比不做更糟，这和「下单/占座」是同一类。
///
/// ## 现在做了什么
///
/// 干净的 WKWebView 容器 + 上游真实用过的几个入口（都不是我编的 URL）。
/// 登录状态由网站自己维护，不抓包、不保存超星凭据。
///
/// ## 以后要真做原生，需要什么
///
/// 需要一份**登录后的真实 HTML**（作业列表页 / 通知页）。
/// 所以工具栏里有一个「导出当前页面 HTML」：登录后点一下，它会把
/// `document.documentElement.outerHTML` 复制到剪贴板，脱敏后发过来，
/// 解析规则就能像 U净 那样从「猜」变成「验证」。
struct XuexitongView: View {
    @StateObject private var holder = WebViewHolder()
    @State private var exportResult: String?

    private let home = URL(string: "https://i.chaoxing.com")!

    /// 入口都用上游 Kotlin 里真实出现过的地址，没有一条是我凭印象写的。
    private let entries: [(title: String, systemImage: String, url: String)] = [
        ("首页", "house", "https://i.chaoxing.com"),
        ("通知", "bell", "https://notice.chaoxing.com/pc/notice/myNotice"),
        ("课程", "books.vertical", "https://mooc1.chaoxing.com/"),
        ("办公", "square.grid.2x2", "https://office.chaoxing.com"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            if holder.isLoading {
                ProgressView()
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            }

            entryBar
            WebViewContainer(webView: holder.webView)

            if holder.loadFailed {
                errorBanner
            }
        }
        .navigationTitle("学习通")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        holder.exportHTML { result in
                            exportResult = result
                        }
                    } label: {
                        Label("导出当前页面 HTML", systemImage: "doc.text.magnifyingglass")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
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
        .alert("已复制", isPresented: Binding(
            get: { exportResult != nil },
            set: { if !$0 { exportResult = nil } }
        )) {
            Button("好", role: .cancel) { exportResult = nil }
        } message: {
            Text(exportResult ?? "")
        }
    }

    private var entryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(entries, id: \.url) { entry in
                    Button {
                        holder.open(URL(string: entry.url)!)
                    } label: {
                        Label(entry.title, systemImage: entry.systemImage)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.quaternary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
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

    /// 从入口条跳转（不受 loadedOnce 限制）
    func open(_ url: URL) {
        loadedOnce = true
        isLoading = true
        loadFailed = false
        webView.load(URLRequest(url: url))
    }

    /// 导出当前页面 HTML，用于核对解析规则。
    ///
    /// 只在用户主动点击时执行；不做常驻注入、不上传。复制到剪贴板的文本里
    /// 含有姓名、学号、课程等个人信息，所以提示文案要求先脱敏。
    func exportHTML(completion: @escaping (String) -> Void) {
        let script = "document.documentElement.outerHTML"
        webView.evaluateJavaScript(script) { result, error in
            DispatchQueue.main.async {
                if let error {
                    completion("导出失败：\(error.localizedDescription)")
                    return
                }
                guard let html = result as? String, !html.isEmpty else {
                    completion("当前页面没有可导出的内容（可能还没加载完）")
                    return
                }
                let trimmed = Diagnostics.trim(html, limit: 60_000)
                UIPasteboard.general.string = trimmed
                completion(
                    "已复制 \(trimmed.count) 字符到剪贴板。\n\n"
                    + "HTML 里含姓名、学号、课程等个人信息，发出去之前请先删掉。"
                )
            }
        }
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
