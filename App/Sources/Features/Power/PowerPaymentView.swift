import SwiftUI
import WebKit

struct PowerPaymentView: View {
    @State private var username = ""
    @State private var password = ""
    @State private var token: String?
    @State private var working = false
    @State private var errorText: String?

    var body: some View {
        Group {
            if let token {
                VStack(spacing: 0) {
                    if let errorText {
                        Text(errorText).font(.footnote).foregroundStyle(.red).padding()
                    }
                    PowerPaymentWebView(token: token, errorText: $errorText)
                }
            } else {
                Form {
                    Section("缴费平台登录") {
                        TextField("学号", text: $username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码", text: $password).textContentType(.password)
                    }
                    if let errorText {
                        Section { Text(errorText).foregroundStyle(.red) }
                    }
                    Section {
                        Button {
                            Task { await login() }
                        } label: {
                            HStack {
                                if working { ProgressView() }
                                Text(working ? "登录中…" : "登录并保存")
                            }
                        }
                        .disabled(working || username.isEmpty || password.isEmpty)
                    } footer: {
                        Text("凭据仅保存在本机 Keychain，下次进入自动登录。付款由你在官方平台确认。")
                    }
                }
            }
        }
        .navigationTitle("电费缴纳")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("更换账户") {
                    PowerPaymentCredentials.clear()
                    token = nil
                    password = ""
                    errorText = nil
                }.disabled(working)
            }
        }
        .task {
            guard token == nil, let account = PowerPaymentCredentials.load() else { return }
            username = account.username
            password = account.password
            await login()
        }
    }

    @MainActor private func login() async {
        guard !working else { return }
        working = true
        errorText = nil
        defer { working = false }
        do {
            let session = try await PowerAPI.login(sno: username, password: password)
            try PowerPaymentCredentials.save(.init(username: username, password: password))
            token = session.token
            password = ""
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// 会话键与路由来自官网公开脚本，不将 token 放入 URL 或持久化 WebKit 存储。
private struct PowerPaymentWebView: UIViewRepresentable {
    let token: String
    @Binding var errorText: String?
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let script = PowerPaymentPortal.bootstrapScript(token: token)
        configuration.userContentController.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: PowerPaymentPortal.startURL))
        return webView
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(errorText: $errorText) }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.configuration.userContentController.removeAllUserScripts()
    }
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var errorText: Binding<String?>
        init(errorText: Binding<String?>) { self.errorText = errorText }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }
        private func report(_ error: Error) {
            let failure = error as NSError
            guard failure.code != NSURLErrorCancelled else { return }
            errorText.wrappedValue = "官方缴费页面加载失败（\(failure.code)）：\(error.localizedDescription)"
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }
    }
}
