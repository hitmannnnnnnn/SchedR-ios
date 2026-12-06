import XCTest
@testable import SchedR

/// 课表缓存：学期归档、最新份选择、老缓存迁移、损坏兜底。
///
/// 这块是「同步一次失败也不能丢课表」的底座，之前没有直接测试，
/// 只有间接覆盖（`EffectiveCoursesTests` 里建过实例）。
final class ScheduleCacheTests: XCTestCase {

    private var directory: URL!
    private var cache: ScheduleCache!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cache = ScheduleCache(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func course(_ name: String, day: Int = 1, start: Int, end: Int) -> CourseBlock {
        CourseBlock(
            name: name, place: "明理楼101", teacher: "李四", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: [1, 2, 3], weeksText: "1-3周"
        )
    }

    private func schedule(
        xnm: Int, term: Int, fetchedAt: Int64 = 1_700_000_000_000,
        courses: [CourseBlock]? = nil
    ) -> CachedSchedule {
        CachedSchedule(
            xnm: xnm, term: term, fetchedAt: fetchedAt,
            student: StudentInfo(name: "张三"),
            courses: courses ?? [course("高等数学", start: 1, end: 2)]
        )
    }

    private var latestFile: URL { directory.appendingPathComponent("schedule_cache.json") }
    private var termsDir: URL { directory.appendingPathComponent("schedule_terms") }

    // MARK: - 写入

    func testSaveWritesLatestAndTermFile() throws {
        XCTAssertTrue(try cache.save(schedule(xnm: 2026, term: 1)))

        XCTAssertTrue(FileManager.default.fileExists(atPath: latestFile.path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: termsDir.appendingPathComponent("2026_1.json").path
            ),
            "每个学期都要留一份归档"
        )
    }

    func testSavingOlderTermDoesNotOverwriteLatest() throws {
        try cache.save(schedule(xnm: 2026, term: 2))
        let replaced = try cache.save(schedule(xnm: 2026, term: 1))

        XCTAssertFalse(replaced, "旧学期不应替换最新快照")
        XCTAssertEqual(cache.load()?.term, 2, "最新的仍应是第 2 学期")
        XCTAssertNotNil(
            cache.load(term: TermSpec(xnm: 2026, term: 1)),
            "但旧学期要能按学期读到"
        )
    }

    /// 老版本只有 `schedule_cache.json` 时，再保存一次应把旧快照归档到 terms 目录
    func testLegacySnapshotIsArchivedOnSave() throws {
        // 手工造一份「只有 latest」的旧缓存
        let legacy = schedule(xnm: 2025, term: 2, courses: [course("旧课", start: 3, end: 4)])
        XCTAssertTrue(JsonFileStore.write(legacy, to: latestFile))

        try cache.save(schedule(xnm: 2026, term: 1))

        let archived = termsDir.appendingPathComponent("2025_2.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: archived.path),
                      "覆盖前应把旧快照归档，否则换学期就永久丢上一学期")
    }

    // MARK: - 读取

    func testLoadPicksNewestTerm() throws {
        try cache.save(schedule(xnm: 2025, term: 2))
        try cache.save(schedule(xnm: 2026, term: 1))
        XCTAssertEqual(cache.load()?.xnm, 2026)
        XCTAssertEqual(cache.load()?.term, 1)
    }

    func testLoadPrefersNewerFetchWithinSameTerm() throws {
        // 直接写两份同学期的归档，只有 fetchedAt 不同
        AppPaths.ensure(termsDir)
        JsonFileStore.write(
            schedule(xnm: 2026, term: 1, fetchedAt: 1_000),
            to: termsDir.appendingPathComponent("2026_1.json")
        )
        JsonFileStore.write(
            schedule(xnm: 2026, term: 1, fetchedAt: 9_000),
            to: termsDir.appendingPathComponent("2026_1_b.json")
        )
        XCTAssertEqual(cache.load()?.fetchedAt, 9_000, "同学期取抓取时间更晚的")
    }

    func testCorruptLatestFallsBackToTermFile() throws {
        AppPaths.ensure(termsDir)
        JsonFileStore.write(
            schedule(xnm: 2026, term: 1), to: termsDir.appendingPathComponent("2026_1.json")
        )
        try Data("这不是 JSON".utf8).write(to: latestFile)

        XCTAssertEqual(cache.load()?.xnm, 2026, "最新文件损坏时应回落到学期归档")
    }

    func testCorruptTermFileIsIgnored() throws {
        AppPaths.ensure(termsDir)
        try Data("坏数据".utf8).write(to: termsDir.appendingPathComponent("2026_1.json"))
        XCTAssertNil(cache.load(), "全坏时返回 nil，不崩")
    }

    func testLoadSpecificTermReturnsNilWhenAbsent() throws {
        try cache.save(schedule(xnm: 2026, term: 1))
        XCTAssertNil(cache.load(term: TermSpec(xnm: 2024, term: 2)))
    }

    func testLoadSpecificTermFallsBackToLatest() {
        // 只有最新一份、没有该学期的归档文件时，若学期相同应能读到
        XCTAssertTrue(JsonFileStore.write(schedule(xnm: 2026, term: 1), to: latestFile))
        XCTAssertNotNil(cache.load(term: TermSpec(xnm: 2026, term: 1)))
    }

    // MARK: - 老缓存合并

    /// 老缓存里同一门课被拆成单节，读出来要合并成一整块
    func testSplitCoursesAreMergedOnRead() throws {
        let split = CachedSchedule(
            xnm: 2026, term: 1, fetchedAt: 1,
            student: StudentInfo(),
            courses: [
                course("高等数学", start: 1, end: 1),
                course("高等数学", start: 2, end: 2),
            ]
        )
        XCTAssertTrue(JsonFileStore.write(split, to: latestFile))

        let loaded = cache.load()
        XCTAssertEqual(loaded?.courses.count, 1, "相邻两节应合并为一门课")
        XCTAssertEqual(loaded?.courses.first?.startPeriod, 1)
        XCTAssertEqual(loaded?.courses.first?.endPeriod, 2)
    }

    // MARK: - 清理

    func testClearRemovesEverything() throws {
        try cache.save(schedule(xnm: 2026, term: 1))
        cache.clear()

        XCTAssertFalse(FileManager.default.fileExists(atPath: latestFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: termsDir.path))
        XCTAssertNil(cache.load())
    }

    func testClearOnEmptyCacheIsSafe() {
        cache.clear()
        cache.clear()
        XCTAssertNil(cache.load())
    }

    // MARK: - 写盘失败

    /// 最新文件的位置被目录占住 → 写入必然失败。
    /// 这时必须抛错，而不是静默返回：调用方会据此决定要不要记「同步成功」。
    func testSaveThrowsWhenLatestCannotBeWritten() throws {
        AppPaths.ensure(termsDir)
        // 用目录占住 schedule_cache.json 的位置
        try FileManager.default.createDirectory(at: latestFile, withIntermediateDirectories: true)

        XCTAssertThrowsError(try cache.save(schedule(xnm: 2026, term: 1))) { error in
            XCTAssertEqual(
                error as? ScheduleCache.CacheError,
                .writeFailed("schedule_cache.json")
            )
        }
    }

    /// 学期归档写不进去时也要抛 —— 否则「换学期不丢旧数据」的保证是假的
    func testSaveThrowsWhenTermFileCannotBeWritten() throws {
        // 把 terms 目录名占成普通文件，导致无法创建归档目录/文件
        XCTAssertTrue(JsonFileStore.write("占位".data(using: .utf8)!, to: termsDir))

        XCTAssertThrowsError(try cache.save(schedule(xnm: 2026, term: 1)))
    }

    /// 写失败的错误文案要说清是哪份文件，便于排障
    func testWriteFailureMessageMentionsFile() throws {
        let error = ScheduleCache.CacheError.writeFailed("schedule_cache.json")
        let message = try XCTUnwrap(error.errorDescription)
        XCTAssertTrue(message.contains("schedule_cache.json"))
        XCTAssertTrue(message.contains("磁盘"))
    }
}
