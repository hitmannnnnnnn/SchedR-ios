import SwiftUI
import WebKit

/// 扫码签到的网页容器。
///
/// 签到这一步服务端是用网页处理的（我的预约 → 扫桌上的码 → 打开带参数的链接），
/// 所以这里和「学习通」页用同一个 `WKWebsiteDataStore`，登录态才认。
struct SeatCheckInView: View {
    let url: URL
    let title: String

    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ZStack {
                SeatCheckInWebView(url: url, loading: $loading, failed: $failed)
                if loading {
                    ProgressView().controlSize(.large)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .overlay(alignment: .bottom) {
                if failed {
                    Text("页面没加载出来。可能是学习通登录态过期，先去「学习通」页登录一次。")
                        .font(.caption)
                        .padding(10)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding()
                }
            }
        }
    }
}

private struct SeatCheckInWebView: UIViewRepresentable {
    let url: URL
    @Binding var loading: Bool
    @Binding var failed: Bool

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // 与「学习通」页共用默认数据存储，cookie 才连得上
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(loading: $loading, failed: $failed)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let loadingBinding: Binding<Bool>
        private let failedBinding: Binding<Bool>

        init(loading: Binding<Bool>, failed: Binding<Bool>) {
            loadingBinding = loading
            failedBinding = failed
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loadingBinding.wrappedValue = false
            failedBinding.wrappedValue = false
        }

        func webView(
            _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error
        ) {
            loadingBinding.wrappedValue = false
            failedBinding.wrappedValue = true
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            loadingBinding.wrappedValue = false
            failedBinding.wrappedValue = true
        }
    }
}
