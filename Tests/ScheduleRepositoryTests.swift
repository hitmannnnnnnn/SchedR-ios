import XCTest
@testable import SchedR

/// 课表 JSON 解析 / 学期推算 / 异动检测 / 缓存往返。
/// 这些是纯逻辑，不依赖网络，也不依赖 Python，适合在 CI 里稳定跑。
final class ScheduleRepositoryTests: XCTestCase {

    // MARK: - 测试数据

    /// 结构与 Python `schedule_bridge.fetch_schedule` 的输出一致
    private let fixture = """
    {
      "username": "张三",
      "class_name": "计算机2101",
      "term_start": "2026-9-7",
      "courses": [
        {"course":"高等数学","place":"明理楼101","teacher":"李四","campus":"主校区",
         "week_day":1,"section":"1","weeks_arr":[1,2,3,4,5],"weeks_text":"1-5周"},
        {"course":"高等数学","place":"明理楼101","teacher":"李四","campus":"主校区",
         "week_day":1,"section":"2","weeks_arr":[1,2,3,4,5],"weeks_text":"1-5周"},
        {"course":"大学英语","place":"外语楼201","teacher":"王五","campus":"主校区",
         "week_day":2,"section":"3-4","weeks_arr":[1,2,3,4,5,6,7,8],"weeks_text":"1-8周"}
      ]
    }
    """

    // MARK: - 解析

    func testParseMergesContiguousPeriods() throws {
        let schedule = try XCTUnwrap(
            ScheduleRepository.parseBridgeJSON(fixture, account: "2021001",
                                               term: TermSpec(xnm: 2026, term: 1))
        )

        // 高数被拆成 section=1 与 section=2 两条，应合并成一整块
        XCTAssertEqual(schedule.courses.count, 2, "两条高数应合并为一条")
        let first = try XCTUnwrap(schedule.courses.first)
        XCTAssertEqual(first.name, "高等数学")
        XCTAssertEqual(first.startPeriod, 1)
        XCTAssertEqual(first.endPeriod, 2, "连堂合并后应覆盖 1-2 节")
        XCTAssertEqual(first.weeks, [1, 2, 3, 4, 5])
        XCTAssertEqual(schedule.student.name, "张三")
        XCTAssertEqual(schedule.student.className, "计算机2101")
        XCTAssertEqual(schedule.student.studentId, "2021001")
    }

    func testParseRejectsInvalidWeekDay() {
        let bad = """
        {"courses":[{"course":"坏数据","week_day":9,"section":"1","weeks_arr":[1]}]}
        """
        let schedule = ScheduleRepository.parseBridgeJSON(
            bad, account: "x", term: TermSpec(xnm: 2026, term: 1)
        )
        XCTAssertEqual(schedule?.courses.count, 0, "week_day 不在 1...7 应被丢弃")
    }

    // MARK: - 节次解析

    func testParseSectionVariants() {
        XCTAssertEqual(ScheduleRepository.parseSection("1-2").0, 1)
        XCTAssertEqual(ScheduleRepository.parseSection("1-2").1, 2)
        XCTAssertEqual(ScheduleRepository.parseSection("3").0, 3)
        XCTAssertEqual(ScheduleRepository.parseSection("3").1, 3)
        // 只取第一段
        XCTAssertEqual(ScheduleRepository.parseSection("1-2,5-6").0, 1)
        XCTAssertEqual(ScheduleRepository.parseSection("1-2,5-6").1, 2)
        // 反序也要规整
        XCTAssertEqual(ScheduleRepository.parseSection("4-2").0, 2)
        XCTAssertEqual(ScheduleRepository.parseSection("4-2").1, 4)
        // 空串兜底
        XCTAssertEqual(ScheduleRepository.parseSection("").0, 1)
    }

    // MARK: - 校历开学日期

    func testTermStartParsing() throws {
        let day = try XCTUnwrap(ScheduleRepository.termStartEpochDay(from: fixture))
        // 2026-09-07 与 1970-01-01 相差的天数，与 Python 侧 toEpochDay 口径一致
        let expected: Int64 = 20703
        XCTAssertEqual(day, expected, "2026-09-07 的 epochDay")

        // 日期缺失时返回 nil
        XCTAssertNil(ScheduleRepository.termStartEpochDay(from: "{}"))
        XCTAssertNil(ScheduleRepository.termStartEpochDay(from: "{\"term_start\":\"\"}"))
    }
    // MARK: - 异动检测

    func testDiffDetectsAddedCourse() throws {
        let old = try XCTUnwrap(
            ScheduleRepository.parseBridgeJSON(fixture, account: "x",
                                               term: TermSpec(xnm: 2026, term: 1))
        )
        let newer = """
        {"courses":[
          {"course":"高等数学","place":"明理楼101","teacher":"李四","week_day":1,"section":"1-2","weeks_arr":[1,2,3,4,5]},
          {"course":"大学英语","place":"外语楼201","teacher":"王五","week_day":2,"section":"3-4","weeks_arr":[1,2,3,4,5,6,7,8]},
          {"course":"体育","place":"体育馆","teacher":"赵六","week_day":3,"section":"5-6","weeks_arr":[1,2,3,4]}
        ]}
        """
        let new = try XCTUnwrap(
            ScheduleRepository.parseBridgeJSON(newer, account: "x",
                                               term: TermSpec(xnm: 2026, term: 1))
        )

        let changes = ScheduleRepository.diffSchedule(old: old, new: new, now: 1000)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.type, ChangeType.added)
        XCTAssertEqual(changes.first?.course, "体育")
    }

    func testDiffDetectsRemovedCourse() throws {
        let old = try XCTUnwrap(
            ScheduleRepository.parseBridgeJSON(fixture, account: "x",
                                               term: TermSpec(xnm: 2026, term: 1))
        )
        let newer = """
        {"courses":[
          {"course":"高等数学","place":"明理楼101","teacher":"李四","week_day":1,"section":"1-2","weeks_arr":[1,2,3,4,5]}
        ]}
        """
        let new = try XCTUnwrap(
            ScheduleRepository.parseBridgeJSON(newer, account: "x",
                                               term: TermSpec(xnm: 2026, term: 1))
        )
        let changes = ScheduleRepository.diffSchedule(old: old, new: new, now: 1000)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.type, ChangeType.removed)
        XCTAssertEqual(changes.first?.course, "大学英语")
    }

    // MARK: - 缓存往返

    func testScheduleCacheRoundTrip() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-cache-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = ScheduleCache(directory: temp)
        let schedule = try XCTUnwrap(
            ScheduleRepository.parseBridgeJSON(fixture, account: "x",
                                               term: TermSpec(xnm: 2026, term: 1))
        )

        XCTAssertTrue(try cache.save(schedule))
        let loaded = try XCTUnwrap(cache.load())
        XCTAssertEqual(loaded.xnm, 2026)
        XCTAssertEqual(loaded.term, 1)
        XCTAssertEqual(loaded.courses.count, schedule.courses.count)
        XCTAssertEqual(loaded.student.name, "张三")

        // 指定学期读取
        let byTerm = try XCTUnwrap(cache.load(term: TermSpec(xnm: 2026, term: 1)))
        XCTAssertEqual(byTerm.courses.count, 2)
        // 没存过的学期返回 nil
        XCTAssertNil(cache.load(term: TermSpec(xnm: 2020, term: 2)))
    }

    func testNewerSemesterReplacesLatest() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-cache-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }

        let cache = ScheduleCache(directory: temp)
        var older = CachedSchedule(xnm: 2025, term: 2)
        older.courses = []
        var newer = CachedSchedule(xnm: 2026, term: 1)
        newer.courses = []

        XCTAssertTrue(try cache.save(older))
        XCTAssertTrue(try cache.save(newer), "更新的学期应成为 latest")
        XCTAssertEqual(cache.load()?.xnm, 2026)

        // 回写更旧的学期不应覆盖 latest
        XCTAssertFalse(try cache.save(older), "更旧的学期不应覆盖 latest")
        XCTAssertEqual(cache.load()?.xnm, 2026)
    }
}
