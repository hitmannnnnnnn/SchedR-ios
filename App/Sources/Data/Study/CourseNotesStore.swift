import Foundation
import UserNotifications

/// 课程笔记的本地存储。
///
/// 三种类型（作业 / 笔记 / 考点）共用一张表，只是 `kind` 不同 ——
/// 用户心里「这门课要交什么、老师讲了什么、考什么」本来就是同一处翻。
final class CourseNotesStore {
    private let file: URL
    private let lock = NSLock()

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("course_notes.json")
    }

    func all() -> [CourseNote] {
        lock.lock()
        defer { lock.unlock() }
        return JsonFileStore.read([CourseNote].self, from: file) ?? []
    }

    func notes(forCourse course: String) -> [CourseNote] {
        all()
            .filter { $0.course == course }
            .sorted { lhs, rhs in
                if lhs.done != rhs.done { return !lhs.done }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    /// - Returns: 是否真的写成功。调用方要据此提示「没保存上」——
    ///   否则用户以为笔记记下了，重启后发现没了。
    @discardableResult
    func upsert(_ note: CourseNote) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var current = JsonFileStore.read([CourseNote].self, from: file) ?? []
        if let index = current.firstIndex(where: { $0.id == note.id }) {
            current[index] = note
        } else {
            current.append(note)
        }
        return JsonFileStore.write(current, to: file)
    }

    @discardableResult
    func remove(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let current = JsonFileStore.read([CourseNote].self, from: file) ?? []
        return JsonFileStore.write(current.filter { $0.id != id }, to: file)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.remove(file)
    }

    /// 各类型的计数，用于课程详情页展示「3 条作业 / 2 条笔记」
    static func counts(_ notes: [CourseNote]) -> [NoteKind: Int] {
        var result: [NoteKind: Int] = [:]
        for note in notes {
            result[note.kind, default: 0] += 1
        }
        return result
    }

    /// 待办（未完成）的作业 / 考点，按提醒时间排
    static func pending(_ notes: [CourseNote]) -> [CourseNote] {
        notes
            .filter { !$0.done }
            .sorted { lhs, rhs in
                let l = lhs.remindAt ?? Int64.max
                let r = rhs.remindAt ?? Int64.max
                if l != r { return l < r }
                return lhs.updatedAt > rhs.updatedAt
            }
    }
}

/// 笔记提醒：把 `remindAt` 落成一条本地通知。
///
/// 与上课提醒分开管理（不同的 identifier 前缀），互不干扰。
enum NoteReminderScheduler {

    static let identifierPrefix = "note-reminder|"

    @discardableResult
    static func schedule(_ note: CourseNote, courseName: String) async -> Bool {
        guard let fireAt = note.remindAt, fireAt > 0 else { return false }
        let date = Date(timeIntervalSince1970: Double(fireAt) / 1000)
        guard date > Date() else { return false }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }

        let content = UNMutableNotificationContent()
        content.title = courseName.isEmpty ? "课程提醒" : courseName
        content.body = note.content.isEmpty ? note.kind.label : String(note.content.prefix(60))
        content.sound = .default
        content.threadIdentifier = "note-reminder"

        var components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: date
        )
        components.second = 0

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(
            identifier: identifierPrefix + note.id, content: content, trigger: trigger
        )
        return (try? await center.add(request)) != nil
    }

    static func cancel(noteID: String) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [identifierPrefix + noteID])
    }

    static func cancelAll() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }
}
