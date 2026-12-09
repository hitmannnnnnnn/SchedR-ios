import SwiftUI
import WebKit
import CoreImage.CIFilterBuiltins

@MainActor @Observable
final class ExpressModel {
    var platform: ExpressPlatform = .taobao
    var busy = false
    var identity = ""
    var identityAt: Date?
    var identityError = ""
    var parcelError = ""
    var parcels: [ExpressParcel]?
    var showLogin = false
    var loginError = ""
    private let signature = PddSignature()
    var webView: WKWebView?
    var cookies: [ExpressCookie] { ExpressCredentials.load(platform) }
    var connected: Bool { platform.hasCredential(cookies) }

    func resetResult() {
        identity = ""; identityAt = nil; identityError = ""; parcelError = ""; parcels = nil
    }
    func prepareLogin() {
        loginError = ""; showLogin = true
    }
    func finishLogin() async {
        guard let webView else { return }
        let wanted = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            .filter { platform.accepts(domain: $0.domain) }.map(ExpressCookie.init)
        guard platform.hasCredential(wanted) else { loginError = "尚未取得平台登录态，请完成官方页面登录"; return }
        do {
            guard let agent = try await webView.evaluateJavaScript("navigator.userAgent") as? String,
                  !agent.isEmpty, agent.count < 1024, !agent.contains("\n"), !agent.contains("\r") else {
                throw ExpressFailure.message("未取得本机浏览器信息，请重试")
            }
            try ExpressCredentials.save(wanted, platform: platform, userAgent: agent)
            showLogin = false
            await refresh()
        } catch { loginError = error.localizedDescription }
    }
    func refresh() async {
        guard !busy else { return }
        resetResult()
        guard connected else { return }
        busy = true
        defer { busy = false }
        let client = ExpressClient(platform: platform, cookies: cookies, signatureProvider: { [signature] in try await signature.generate() })
        do { identity = try await client.identity(); identityAt = Date() }
        catch { identityError = error.localizedDescription }
        guard !Task.isCancelled else { return }
        do { parcels = try await client.parcels(); try await client.persist() }
        catch { parcelError = error.localizedDescription }
    }
    func logout() {
        ExpressCredentials.clear(platform)
        webView = nil; resetResult()
    }
}

struct ExpressView: View {
    @State private var state = ExpressModel()
    @State private var now = Date()
    @Environment(\.scenePhase) private var scenePhase
    private let ticker = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            Section {
                Picker("平台", selection: $state.platform) {
                    ForEach(ExpressPlatform.allCases) { Text($0.title).tag($0) }
                }
                .disabled(state.busy)
            }
            if !state.connected {
                Section { Button("登录\(state.platform.title)") { state.prepareLogin() } }
            } else {
                Section("身份码") {
                    if let at = state.identityAt, now.timeIntervalSince(at) < 60, !state.identity.isEmpty {
                        if let image = barcode(state.identity) {
                            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                                .frame(maxWidth: .infinity, minHeight: 140).padding().background(.white)
                                .accessibilityLabel("\(state.platform.title)身份码")
                        } else { Text("身份码无法生成条码").foregroundStyle(.red) }
                        Text(state.identity).font(.headline.monospaced()).textSelection(.enabled)
                        Text("更新于 \(at.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                    } else if !state.identityError.isEmpty { Text(state.identityError).foregroundStyle(.red) }
                    else if state.busy { ProgressView("正在查询") }
                    else { Text("请刷新身份码") }
                }
                Section("包裹") {
                    if !state.parcelError.isEmpty { Text(state.parcelError).foregroundStyle(.red) }
                    else if let parcels = state.parcels {
                        if parcels.isEmpty { Text("平台返回暂无包裹") }
                        ForEach(parcels) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                if !item.station.isEmpty { Text(item.station).font(.headline) }
                                if !item.pickupCode.isEmpty { Text(item.pickupCode).font(.title2.bold()).textSelection(.enabled) }
                                if !item.summary.isEmpty { Text(item.summary).font(.subheadline) }
                                if !item.number.isEmpty { Text(item.number).font(.caption.monospaced()).textSelection(.enabled) }
                            }.padding(.vertical, 6)
                        }
                    } else if state.busy { ProgressView() }
                }
                Section {
                    Button("刷新") { Task { await state.refresh() } }.disabled(state.busy)
                    Button("重新登录") { state.prepareLogin() }.disabled(state.busy)
                    Button("退出登录", role: .destructive) { state.logout() }.disabled(state.busy)
                }
            }
        }
        .navigationTitle("快递取件")
        .refreshable { await state.refresh() }
        .task { await state.refresh() }
        .onChange(of: state.platform) { _, _ in
            state.webView = nil; state.resetResult()
            Task { await state.refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { state.identity = ""; state.identityAt = nil }
        }
        .onReceive(ticker) { now = $0 }
        .sheet(isPresented: $state.showLogin) {
            NavigationStack {
                VStack(spacing: 0) {
                    if !state.loginError.isEmpty { Text(state.loginError).foregroundStyle(.red).padding() }
                    ExpressLoginView(state: state)
                }
                .navigationTitle(state.platform.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { state.showLogin = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("完成登录") { Task { await state.finishLogin() } } }
                }
            }
        }
    }
    private func barcode(_ code: String) -> UIImage? {
        let filter = CIFilter.code128BarcodeGenerator()
        filter.message = Data(code.utf8)
        filter.quietSpace = 12
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output.transformed(by: CGAffineTransform(scaleX: 3, y: 3)), from: output.extent.applying(CGAffineTransform(scaleX: 3, y: 3))) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// 官方网页完成登录及人工验证，不伪造客户端身份。
private struct ExpressLoginView: UIViewRepresentable {
    let state: ExpressModel
    func makeCoordinator() -> Coordinator { Coordinator(state) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        state.webView = view
        Task { @MainActor in
            for item in state.cookies { if let cookie = item.cookie { await config.websiteDataStore.httpCookieStore.setCookie(cookie) } }
            view.load(URLRequest(url: state.platform.loginURL))
        }
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.navigationDelegate = nil; uiView.uiDelegate = nil
    }
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var state: ExpressModel?
        init(_ state: ExpressModel) { self.state = state }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { state?.loginError = "官方页面加载失败：\(error.localizedDescription)" }
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, url.scheme == "https" || url.absoluteString == "about:blank" else {
                state?.loginError = "该页面要求跳转其他客户端，请使用网页提供的登录方式"
                decisionHandler(.cancel); return
            }
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil, action.request.url?.scheme == "https" { webView.load(action.request) }
            return nil
        }
    }
}
