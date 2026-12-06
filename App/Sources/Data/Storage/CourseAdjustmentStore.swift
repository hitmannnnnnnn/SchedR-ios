import Foundation

/// 调课 / 停课规则的本地存储。
///
/// 存在独立 JSON 里，不走课表缓存、也不走设置：
///  · 不进教务缓存 —— 缓存每次同步全量覆盖，写进去等于白写；
///  · 不走 UserDefaults —— 这类规则会随学期积累，条目数量和结构都可能变，
///    独立文件更好迁移，出问题也能直接删掉重置。
final class CourseAdjustmentStore {
    private let file: URL
    private let lock = NSLock()

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("course_adjustments.json")
    }

    func load() -> [CourseAdjustment] {
        lock.lock()
        defer { lock.unlock() }
        return JsonFileStore.read([CourseAdjustment].self, from: file) ?? []
    }

    /// - Returns: 是否真的写成功。空列表视为「删掉文件」，删失败也算失败。
    ///
    /// ★ 必须返回结果：调用方（详情页）要据此告诉用户「没保存上」。
    ///   之前写失败只会静默丢失 —— 用户设了停课，界面看起来生效，
    ///   下次进来又变回原样，没人知道发生了什么。
    @discardableResult
    func save(_ list: [CourseAdjustment]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if list.isEmpty {
            return JsonFileStore.remove(file)
        }
        return JsonFileStore.write(list, to: file)
    }

    /// 新增或替换一条规则。
    ///
    /// 判重维度：同一门课 + 同一周 + 同一种动作。
    ///  · 同一周对同一门课再设一次停课 → 覆盖（不叠加）
    ///  · 同一周对同一门课再设一次调课 → 覆盖（改主意换地点 / 时间）
    ///  · 停课和调课可以同时存在（先调一次，后又决定停掉，后者优先）
    @discardableResult
    func upsert(_ item: CourseAdjustment) -> Bool {
        let current = load()
        let next = current.filter {
            !($0.courseKey == item.courseKey && $0.week == item.week && $0.kind == item.kind)
        } + [item]
        return save(next)
    }

    @discardableResult
    func remove(_ item: CourseAdjustment) -> Bool {
        save(load().filter {
            !($0.courseKey == item.courseKey && $0.week == item.week && $0.kind == item.kind)
        })
    }

    /// 某门课的全部调整（用于详情页展示「这门课有哪些周被调整过」）。
    func forCourse(_ courseKey: String) -> [CourseAdjustment] {
        load().filter { $0.courseKey == courseKey }.sorted { $0.week < $1.week }
    }

    /// 某一周生效的全部调整。
    func forWeek(_ week: Int) -> [CourseAdjustment] {
        load().filter { $0.week == week }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.remove(file)
    }
}
