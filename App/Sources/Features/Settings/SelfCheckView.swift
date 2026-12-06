import SwiftUI

/// 启动自检页面。
///
/// 给「刚把包装到手机上、不知道哪里不对」的情况用：
/// 点一下列出内嵌 Python、数据目录、App Group、通知权限的状态，
/// 失败项会说明具体原因，还能一键复制报告。
struct SelfCheckView: View {
    @State private var items: [SelfCheckItem] = []
    @State private var running = false
    @State private var copied = false

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: SelfCheck.hasBlockingFailure(items)
                          ? "xmark.octagon" : "checkmark.seal")
                        .foregroundStyle(SelfCheck.hasBlockingFailure(items) ? .red : .green)
                    Text(SelfCheck.summary(items))
                        .font(.subheadline)
                    Spacer()
                    if running { ProgressView() }
                }
            } header: {
                Text("结论")
            } footer: {
                Text("只做本地只读检查，不联网、不读取你的账号信息。")
            }

            ForEach(items) { item in
                Section {
                    LabeledContent {
                        Text(item.status.label)
                            .font(.caption)
                            .foregroundStyle(color(item.status))
                    } label: {
                        Label(item.title, systemImage: item.status.symbol)
                            .foregroundStyle(.primary)
                    }
                    if !item.detail.isEmpty {
                        Text(item.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

            Section {
                Button {
                    Task { await run() }
                } label: {
                    Label("重新检查", systemImage: "arrow.clockwise")
                }
                .disabled(running)

                Button {
                    UIPasteboard.general.string = SelfCheck.report(
                        items, appVersion: AppInfo.detailLine()
                    )
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制报告", systemImage: "doc.on.doc")
                }
                .disabled(items.isEmpty)
            }
        }
        .navigationTitle("启动自检")
        .navigationBarTitleDisplayMode(.inline)
        .task { if items.isEmpty { await run() } }
    }

    private func color(_ status: SelfCheckItem.Status) -> Color {
        switch status {
        case .ok: return .green
        case .warning: return .orange
        case .failed: return .red
        }
    }

    private func run() async {
        running = true
        defer { running = false }

        var results: [SelfCheckItem] = []

        // 1) 内嵌 Python：侧载重签最容易坏的一环
        let bridge = PyBridge.shared
        do {
            try bridge.start()
            try bridge.selftest()
            let info = (try? bridge.call("urp_bridge", "platform_info")) ?? ""
            // 再逐个 import 扩展模块：真机上最常坏的就是这一步
            let probe = (try? bridge.call("urp_bridge", "import_probe")) ?? ""
            let broken = probe
                .split(separator: ",")
                .filter { !$0.hasSuffix("=ok") }
                .map(String.init)

            results.append(SelfCheckItem(
                id: "python",
                title: "内嵌 Python",
                status: broken.isEmpty ? .ok : .failed,
                detail: broken.isEmpty
                    ? (info.isEmpty ? "解释器已启动，扩展模块全部可用" : info)
                    : "这些扩展模块加载失败：\n" + broken.joined(separator: "\n")
            ))
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            results.append(SelfCheckItem(
                id: "python",
                title: "内嵌 Python",
                status: .failed,
                detail: """
                解释器没能启动：\(message)
                这通常是侧载时 Python.framework 没有被正确重签。
                """
            ))
        }

        // 2) 数据目录
        let container = AppPaths.container
        AppPaths.ensure(container)
        results.append(SelfCheck.writableContainer(container))

        // 3) App Group（侧载时预期不可用）
        results.append(SelfCheck.appGroup(
            FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: AppPaths.appGroupID
            )
        ))

        // 4) 通知权限
        let authorized = await ClassReminderScheduler.isAuthorized()
        results.append(SelfCheckItem(
            id: "notifications",
            title: "通知权限",
            status: authorized ? .ok : .warning,
            detail: authorized
                ? "已授权，上课提醒可以正常发出"
                : "未授权。到「设置 → 通知 → SchedR」里打开，否则提醒不会弹出"
        ))

        // 5) 版本信息
        results.append(SelfCheckItem(
            id: "build",
            title: "版本",
            status: .ok,
            detail: AppInfo.detailLine()
        ))

        items = results
    }
}
