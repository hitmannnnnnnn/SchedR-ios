import Foundation

/// 启动自检：回答一个很具体的问题 —— **这个包在这台手机上能不能跑**。
///
/// 为什么需要它：侧载（Sideloadly / AltStore）会重新签名整个包，
/// 内嵌的 CPython 是最容易出问题的一环。真出问题时用户看到的是白屏或闪退，
/// 拿不到任何线索；而这个页面能直接说出「Python 没起来：xxx」。
///
/// 这里只做**只读、无副作用、不联网**的检查 —— 不发送任何账号信息。
struct SelfCheckItem: Identifiable, Equatable {
    enum Status: String, Equatable {
        case ok
        case warning
        case failed

        var label: String {
            switch self {
            case .ok: return "正常"
            case .warning: return "注意"
            case .failed: return "失败"
            }
        }

        var symbol: String {
            switch self {
            case .ok: return "checkmark.circle"
            case .warning: return "exclamationmark.triangle"
            case .failed: return "xmark.octagon"
            }
        }
    }

    var id: String
    var title: String
    var status: Status
    var detail: String
}

enum SelfCheck {

    /// 汇总：「5 项检查 · 4 正常 · 1 失败」
    static func summary(_ items: [SelfCheckItem]) -> String {
        guard !items.isEmpty else { return "还没有检查结果" }
        let failed = items.filter { $0.status == .failed }.count
        let warning = items.filter { $0.status == .warning }.count
        let ok = items.count - failed - warning

        var parts = ["\(items.count) 项检查", "\(ok) 正常"]
        if warning > 0 { parts.append("\(warning) 注意") }
        if failed > 0 { parts.append("\(failed) 失败") }
        return parts.joined(separator: " · ")
    }

    /// 整体结论：有没有阻断性问题
    static func hasBlockingFailure(_ items: [SelfCheckItem]) -> Bool {
        items.contains { $0.status == .failed }
    }

    /// 导出成一段可复制的文本（贴给开发者排障用）
    static func report(
        _ items: [SelfCheckItem], appVersion: String, now: Date = Date()
    ) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var lines: [String] = []
        lines.append("SchedR 自检报告")
        lines.append("版本：\(appVersion)")
        lines.append("时间：\(formatter.string(from: now))")
        lines.append("结论：\(summary(items))")
        lines.append("")
        for item in items {
            lines.append("[\(item.status.label)] \(item.title)")
            if !item.detail.isEmpty {
                lines.append("    \(item.detail.replacingOccurrences(of: "\n", with: "\n    "))")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 具体检查

    /// App Group：侧载时必然不可用，小组件因此读不到数据。
    static func appGroup(_ container: URL?) -> SelfCheckItem {
        if let container {
            return SelfCheckItem(
                id: "appgroup",
                title: "App Group 共享容器",
                status: .ok,
                detail: container.path
            )
        }
        return SelfCheckItem(
            id: "appgroup",
            title: "App Group 共享容器",
            status: .warning,
            detail: """
            不可用。主 App 会自动回退到自己的 Application Support，功能不受影响；
            但小组件与主 App 不在同一个容器里，**小组件会显示为空**。
            免费 Apple ID 侧载无法使用 App Group，这是预期行为。
            """
        )
    }

    /// 数据目录是否可写：写不进去意味着设置、课表都存不住。
    static func writableContainer(_ container: URL) -> SelfCheckItem {
        let probe = container.appendingPathComponent(".selfcheck-probe")
        do {
            try FileManager.default.createDirectory(
                at: container, withIntermediateDirectories: true
            )
            try Data("ok".utf8).write(to: probe)
            try? FileManager.default.removeItem(at: probe)
            return SelfCheckItem(
                id: "container",
                title: "数据目录可写",
                status: .ok,
                detail: container.path
            )
        } catch {
            return SelfCheckItem(
                id: "container",
                title: "数据目录可写",
                status: .failed,
                detail: "写入失败：\(error.localizedDescription)"
            )
        }
    }
}
