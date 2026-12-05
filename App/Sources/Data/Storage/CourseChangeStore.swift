import Foundation

/// 课程异动记录：每次课表同步时对比新旧课表，
/// 检测「新增 / 取消 / 调整（时间或教室变化）」并覆盖保存为最近一次同步的异动列表。
final class CourseChangeStore {
    private let file: URL
    private let lock = NSLock()

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("course_changes.json")
    }

    func save(_ changes: [CourseChange]) {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.write(changes, to: file)
    }

    func load() -> [CourseChange] {
        lock.lock()
        defer { lock.unlock() }
        return JsonFileStore.read([CourseChange].self, from: file) ?? []
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.remove(file)
    }
}
