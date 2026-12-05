import Foundation

/// 课表本地缓存（沙箱 JSON 文件），保证离线可看、秒开。
///
/// 存储形态与 Android 完全一致，便于两边缓存互相导入：
///   <container>/schedule_cache.json          ← 最近一次同步的快照
///   <container>/schedule_terms/{xnm}_{term}.json  ← 每个学期各一份
final class ScheduleCache {
    private let latestFile: URL
    private let termsDir: URL
    private let lock = NSLock()

    init(directory: URL = AppPaths.container) {
        latestFile = directory.appendingPathComponent("schedule_cache.json")
        termsDir = directory.appendingPathComponent("schedule_terms", isDirectory: true)
    }

    /// 保存一份快照。
    /// - Returns: 这份快照是否比已有的「最新」更新（false 表示只是归档了旧学期）
    @discardableResult
    func save(_ schedule: CachedSchedule) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        AppPaths.ensure(termsDir)

        // 把覆盖前的旧快照保留到按学期归档里（对应 pre-v1.5 的单文件缓存升级路径）
        if let legacy = read(latestFile) {
            let previous = termFile(xnm: legacy.xnm, term: legacy.term)
            if !FileManager.default.fileExists(atPath: previous.path) {
                JsonFileStore.write(legacy, to: previous)
            }
        }

        // ★ 这里必须用 loadUnlocked()，不能调 load()。
        //   load() 会再拿一次同一把 NSLock —— 而 NSLock 不可重入，
        //   Kotlin 的 @Synchronized 是可重入的，逐行直译就会死锁（CI 实测卡死）。
        let latest = loadUnlocked()
        let newerOrSame = TermCalculator.shouldReplaceLatest(
            existing: latest.map { TermSpec(xnm: $0.xnm, term: $0.term) },
            incoming: TermSpec(xnm: schedule.xnm, term: schedule.term)
        )

        JsonFileStore.write(schedule, to: termFile(xnm: schedule.xnm, term: schedule.term))
        if newerOrSame {
            JsonFileStore.write(schedule, to: latestFile)
        }
        return newerOrSame
    }

    /// 所有学期里最新的那一份（先比学期，再比抓取时间）。
    func load() -> CachedSchedule? {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked()
    }

    func load(term: TermSpec) -> CachedSchedule? {
        lock.lock()
        defer { lock.unlock() }

        if let exact = read(termFile(xnm: term.xnm, term: term.term)) { return exact }
        guard let latest = loadUnlocked() else { return nil }
        return (latest.xnm == term.xnm && latest.term == term.term) ? latest : nil
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.remove(latestFile)
        try? FileManager.default.removeItem(at: termsDir)
    }

    // MARK: - 内部

    private func loadUnlocked() -> CachedSchedule? {
        var candidates: [CachedSchedule] = []
        if let latest = read(latestFile) { candidates.append(latest) }

        if let files = try? FileManager.default.contentsOfDirectory(
            at: termsDir, includingPropertiesForKeys: nil
        ) {
            for file in files where file.pathExtension == "json" {
                if let s = read(file) { candidates.append(s) }
            }
        }

        return candidates.max { a, b in
            let ra = TermSpec(xnm: a.xnm, term: a.term).rank
            let rb = TermSpec(xnm: b.xnm, term: b.term).rank
            if ra != rb { return ra < rb }
            return a.fetchedAt < b.fetchedAt
        }
    }

    private func read(_ url: URL) -> CachedSchedule? {
        guard var schedule = JsonFileStore.read(CachedSchedule.self, from: url) else { return nil }
        // 老缓存里同一门课是同一天按单节拆开的，读出来先合并 ——
        // 这样升级后不用重新同步，课表立刻是一整块。
        schedule.courses = schedule.courses.mergeContiguousCourses()
        return schedule
    }

    private func termFile(xnm: Int, term: Int) -> URL {
        termsDir.appendingPathComponent("\(xnm)_\(term).json")
    }
}
