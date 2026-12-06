import Foundation

/// 课表异动的展示逻辑（纯函数，便于测试）。
///
/// 上游 `CourseChangeNotifier` 会在检测到异动时发通知；iOS 这边没有后台服务，
/// 所以改成「同步后把异动留在本地，进课表页时用一条横幅提示」。
///
/// 关键口径：
///  · 只展示**最近一次同步**检测出来的异动，不把历史上所有异动堆在一起；
///  · 超过 `freshHours` 小时的不再横幅打扰（用户已经错过了上课时间，
///    再弹「周二换了教室」只是噪音），但仍然可以在列表里查看。
enum CourseChangeSummary {

    struct Section: Equatable {
        /// 「课表有 2 处变动」
        var title: String
        /// 最近一次检测的时间
        var latestDetectedAt: Int64
        var items: [CourseChange]
    }

    /// 超过这个小时数就不再用横幅打扰
    static let freshHours: Int64 = 72

    /// 三种类型的中文标签
    static func label(_ type: String) -> String {
        switch type {
        case ChangeType.added: return "新增"
        case ChangeType.removed: return "取消"
        default: return "调整"
        }
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case ChangeType.added: return "plus.circle"
        case ChangeType.removed: return "minus.circle"
        default: return "arrow.triangle.swap"
        }
    }

    /// 只取最近一次同步的那批异动。
    ///
    /// 同一批的 `detectedAt` 相同（同步时统一打的时间戳），
    /// 所以按 `detectedAt` 分组取最大的一组即可。
    static func latest(_ changes: [CourseChange]) -> [CourseChange] {
        guard let newest = changes.map(\.detectedAt).max() else { return [] }
        return changes
            .filter { $0.detectedAt == newest }
            .sorted { lhs, rhs in
                // 先按类型（新增 → 调整 → 取消），再按课程名，保证顺序稳定
                let order: [String: Int] = [
                    ChangeType.added: 0, ChangeType.changed: 1, ChangeType.removed: 2,
                ]
                let lo = order[lhs.type] ?? 9
                let ro = order[rhs.type] ?? 9
                if lo != ro { return lo < ro }
                return lhs.course < rhs.course
            }
    }

    static func section(from changes: [CourseChange]) -> Section? {
        let items = latest(changes)
        guard !items.isEmpty else { return nil }
        return Section(
            title: "课表有 \(items.count) 处变动",
            latestDetectedAt: items[0].detectedAt,
            items: items
        )
    }

    /// 是否值得用横幅提示（太旧的就只在列表里留着）
    static func isFresh(_ detectedAt: Int64, now: Date = Date()) -> Bool {
        guard detectedAt > 0 else { return false }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let ageHours = (nowMs - detectedAt) / (1000 * 60 * 60)
        return ageHours <= freshHours
    }

    /// 「8 分钟前 / 3 小时前 / 2 天前」
    static func agoText(_ detectedAt: Int64, now: Date = Date()) -> String {
        guard detectedAt > 0 else { return "" }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let minutes = max(0, (nowMs - detectedAt) / (1000 * 60))
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes) 分钟前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) 小时前" }
        return "\(hours / 24) 天前"
    }
}
