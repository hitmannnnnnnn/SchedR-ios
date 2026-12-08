import SwiftUI
import VisionKit

/// 扫码：用系统 `DataScannerViewController` 识别二维码 / 条形码。
///
/// 用途是座位签到与 U净设备码。模拟器不支持，界面会明确提示，而不是给个黑屏。
struct ScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scanned: String?
    @State private var delivered = false

    /// 扫到内容后的回调（不传时保持原有「复制+提示」行为）
    var onScanned: ((String) -> Void)?

    init(onScanned: ((String) -> Void)? = nil) {
        self.onScanned = onScanned
    }

    private var isSupported: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            Group {
                if isSupported {
                    DataScannerRepresentable(onScan: handleScan)
                        .ignoresSafeArea(edges: .bottom)
                        .overlay(alignment: .bottom) {
                            Text("把二维码放进取景框")
                                .font(.footnote)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.thinMaterial, in: Capsule())
                                .padding(.bottom, 24)
                        }
                } else {
                    ContentUnavailableView(
                        "当前设备不支持扫码",
                        systemImage: "camera.viewfinder",
                        description: Text("模拟器或没有可用相机的设备无法扫码，请在真机上使用。")
                    )
                }
            }
            .navigationTitle("扫一扫")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("扫到内容", isPresented: Binding(
                get: { scanned != nil },
                set: { if !$0 { scanned = nil } }
            )) {
                Button("复制") {
                    UIPasteboard.general.string = scanned
                    scanned = nil
                }
                Button("关闭", role: .cancel) { scanned = nil }
            } message: {
                Text(scanned ?? "")
            }
        }
    }

    private func handleScan(_ code: String) {
        guard !delivered, scanned == nil else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if let onScanned {
            delivered = true
            onScanned(code)
            dismiss()
        } else {
            scanned = code
        }
    }
}

// MARK: - 控制器包装

private struct DataScannerRepresentable: UIViewControllerRepresentable {
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr, .code128, .ean13, .code39])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        try? controller.startScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onScan: (String) -> Void

        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            for item in addedItems {
                if case .barcode(let barcode) = item,
                   let payload = barcode.payloadStringValue {
                    onScan(payload)
                }
            }
        }
    }
}
