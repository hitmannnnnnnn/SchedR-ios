import Foundation
import UserNotifications

/// 把 `ReminderPlanner` 排出来的计划落成系统本地通知。
///
/// iOS 的约束：
///  · 待发通知上限 64 条，所以只排未来 7 天并截断到 60 条；
///  · 没有「到点现算」的能力，App 每次进前台 / 同步成功后都要重排；
///  · 全部用非重复的日历触发器，日期是算好的绝对时间。
enum ClassReminderScheduler {

    static let identifierPrefix = "class-reminder|"

    /// 请求通知权限。已经决定过就返回当前结果，不会重复弹窗。
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        @unknown default:
            return false
        }
    }

    /// 清掉旧的课表提醒并重新排期。返回实际排入的通知条数。
    @discardableResult
    static func reschedule(
        settings: AppSettings,
        courses: [CourseBlock],
        term: TermSpec,
        now: Date = Date()
    ) async -> Int {
        let center = UNUserNotificationCenter.current()

        // 只清理自己排的，别动别的模块（如成绩通知）的待发通知
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }

        guard settings.classReminderEnabled else { return 0 }
        guard await requestAuthorization() else { return 0 }

        let planned = ReminderPlanner.plan(
            settings: settings, courses: courses, term: term,
            horizonDays: 7, now: now
        )
        // 留一点余量给其它通知，避免撞上 64 条上限
        let budget = Array(planned.prefix(60))

        var scheduled = 0
        for item in budget {
            let content = UNMutableNotificationContent()
            content.title = title(for: item)
            content.body = item.place.isEmpty ? "地点待定" : item.place
            content.sound = .default
            content.threadIdentifier = "class-reminder"

            var components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: item.fireDate
            )
            components.second = 0

            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(
                identifier: identifierPrefix + item.id,
                content: content,
                trigger: trigger
            )
            if (try? await center.add(request)) != nil {
                scheduled += 1
            }
        }
        return scheduled
    }

    /// 退出登录 / 关闭提醒时清空。
    static func cancelAll() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }
    }

    private static func title(for item: ReminderPlanner.Planned) -> String {
        switch item.kind {
        case .before: return "即将上课 · \(item.courseName)"
        case .start: return "上课时间到 · \(item.courseName)"
        case .end: return "下课了 · \(item.courseName)"
        }
    }
}
