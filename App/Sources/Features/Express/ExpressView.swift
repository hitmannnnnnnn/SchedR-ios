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
    private(set) var nextIdentityRefresh: Date?
    private var revision = 0
    private let signature = PddSignature()
    var webView: WKWebView?
    var cookies: [ExpressCookie] { ExpressCredentials.load(platform) }
    var connected: Bool { platform.hasCredential(cookies) }

    func resetResult() {
        revision += 1
        identity = ""; identityAt = nil; identityError = ""; parcelError = ""; parcels = nil
        nextIdentityRefresh = nil
    }
    func suspendIdentity() {
        revision += 1
        identity = ""; identityAt = nil; identityError = ""; nextIdentityRefresh = nil
    }
    func refreshIfDue(now: Date, active: Bool) async {
        guard ExpressRefreshPolicy.shouldRefresh(nextAttempt: nextIdentityRefresh, now: now, busy: busy, active: active), connected else { return }
        await refresh(identityOnly: true)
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
    func refresh(identityOnly: Bool = false) async {
        guard !busy else { return }
        guard connected else { return }
        busy = true
        defer { busy = false }
        let requestRevision = revision
        identity = ""; identityAt = nil; identityError = ""
        // 失败也限频，不让一秒时钟变成连续重试。
        nextIdentityRefresh = Date().addingTimeInterval(ExpressRefreshPolicy.interval)
        if !identityOnly { parcelError = ""; parcels = nil }
        let client = ExpressClient(platform: platform, cookies: cookies, signatureProvider: { [signature] in try await signature.generate() })
        do {
            let code = try await client.identity()
            guard revision == requestRevision, !Task.isCancelled else { return }
            identity = code; identityAt = Date()
            nextIdentityRefresh = identityAt?.addingTimeInterval(ExpressRefreshPolicy.interval)
        } catch {
            guard revision == requestRevision, !Task.isCancelled else { return }
            identityError = error.localizedDescription
        }
        guard !identityOnly, !Task.isCancelled, revision == requestRevision else { return }
        do {
            let result = try await client.parcels()
            guard revision == requestRevision, !Task.isCancelled else { return }
            parcels = result
            try await client.persist()
        } catch {
            if revision == requestRevision, !Task.isCancelled { parcelError = error.localizedDescription }
        }
    }
    func logout() {
        ExpressCredentials.clear(platform)
        webView = nil; resetResult()
    }
}

struct ExpressView: View {
    @State private var state = ExpressModel()
    @State private var now = Date()
    @State private var enlarged = false
    @State private var visible = false
    @Environment(\.scenePhase) private var scenePhase
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            Section {
                Picker("平台", selection: $state.platform) {
                    ForEach([ExpressPlatform.pdd, .taobao, .jd, .sf]) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(state.busy)
            }
            if !state.connected {
                Section { Button("登录\(state.platform.title)") { state.prepareLogin() } }
            } else {
                Section("身份码") {
                    if ExpressRefreshPolicy.isFresh(state.identityAt, now: now), !state.identity.isEmpty {
                        Button { enlarged = true } label: {
                            ExpressBarcodeView(code: state.identity, large: false).equatable()
                        }.buttonStyle(.plain).accessibilityHint("点击横屏放大")
                        if let at = state.identityAt {
                            Text("更新于 \(at.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                        }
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
        .onAppear { visible = true; now = Date() }
        .onDisappear {
            visible = false
            if !enlarged { state.suspendIdentity() }
        }
        .onChange(of: state.platform) { _, _ in
            state.webView = nil; state.resetResult()
            Task { await state.refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { state.suspendIdentity() }
            else { Task { await state.refreshIfDue(now: Date(), active: (visible || enlarged) && !state.showLogin) } }
        }
        .onReceive(ticker) { date in
            now = date
            Task { await state.refreshIfDue(now: date, active: scenePhase == .active && (visible || enlarged) && !state.showLogin) }
        }
        .fullScreenCover(isPresented: $enlarged) {
            ExpressEnlargedCodeView(state: state)
        }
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
}

private struct ExpressBarcodeView: View, Equatable {
    let code: String
    let large: Bool
    private static let context = CIContext()
    var body: some View {
        VStack(spacing: 12) {
            if let image = barcode(code) {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, minHeight: large ? 100 : 110, maxHeight: large ? 180 : 140)
                    .accessibilityLabel("身份码")
                Text(code)
                    .font(.system(size: large ? 26 : 20, weight: .semibold, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            } else { Text("身份码无法生成条码").foregroundStyle(.red) }
        }
        .padding(16).frame(maxWidth: .infinity).foregroundStyle(.black).background(.white)
    }
    private func barcode(_ code: String) -> UIImage? {
        let filter = CIFilter.code128BarcodeGenerator()
        filter.message = Data(code.utf8)
        filter.quietSpace = 12
        guard let output = filter.outputImage,
              let image = Self.context.createCGImage(output.transformed(by: CGAffineTransform(scaleX: 3, y: 3)), from: output.extent.applying(CGAffineTransform(scaleX: 3, y: 3))) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// 全屏沿设备长边展示条码；本页旋转内容，其他页面继续保持原有竖屏布局。
private struct ExpressEnlargedCodeView: View {
    let state: ExpressModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        GeometryReader { proxy in
            let portrait = proxy.size.height > proxy.size.width
            let width = max(proxy.size.width, proxy.size.height)
            let height = min(proxy.size.width, proxy.size.height)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 12) {
                    HStack {
                        Text(state.platform.title).font(.headline)
                        Spacer()
                        Button { Task { await state.refresh(identityOnly: true) } } label: { Label("刷新", systemImage: "arrow.clockwise") }
                            .disabled(state.busy)
                        Button("关闭") { dismiss() }.padding(.leading, 20)
                    }
                    Spacer(minLength: 0)
                    if ExpressRefreshPolicy.isFresh(state.identityAt, now: context.date), !state.identity.isEmpty {
                        ExpressBarcodeView(code: state.identity, large: true).equatable()
                    } else if state.busy { ProgressView("正在刷新身份码") }
                    else { Text(state.identityError.isEmpty ? "正在等待刷新" : state.identityError).foregroundStyle(.red) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 40).padding(.vertical, 28)
                .frame(width: width, height: height)
                .foregroundStyle(.black).background(.white)
                .rotationEffect(.degrees(portrait ? 90 : 0))
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .background(.white).ignoresSafeArea().statusBarHidden()
        .task {
            // 全屏覆盖时由本页继续驱动时钟；模型的执行门禁避免与主页面重复请求。
            while !Task.isCancelled {
                await state.refreshIfDue(now: Date(), active: scenePhase == .active)
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
            }
        }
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
