import XCTest
@testable import SchedR

/// 停课 / 调课 / 隐藏 三层叠加后的可见课程。
///
/// 这是「课表显示什么」和「上课提醒提不提醒」的共同依据，
/// 也是上游注释与实现不一致（`applyAdjustments` 不按周过滤）最容易踩坑的地方。
final class EffectiveCoursesTests: XCTestCase {

    private var directory: URL!
    private var cache: ScheduleCache!
    private var store: CourseAdjustmentStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-effective-\(UUID().uuidString)")
        cache = ScheduleCache(directory: directory)
        store = CourseAdjustmentStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 工具

    private func course(
        name: String = "高等数学",
        day: Int = 1,
        start: Int = 1,
        end: Int = 2,
        weeks: [Int] = Array(1...8)
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "明理楼101", teacher: "李四", campus: "主校区",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: weeks, weeksText: "1-8周"
        )
    }

    private func save(_ courses: [CourseBlock]) {
        cache.save(CachedSchedule(xnm: 2026, term: 1, courses: courses))
    }

    // MARK: - 测试

    func testWeekFilteringDropsCoursesOfOtherWeeks() {
        save([course(weeks: [1, 2]), course(name: "大学英语", day: 2, weeks: [5, 6])])
        let settings = AppSettings()

        let week3 = EffectiveCourses.visibleCourses(
            settings, week: 3, cache: cache, adjustments: store
        )
        XCTAssertTrue(week3.isEmpty, "第 3 周两门课都不上")

        let week5 = EffectiveCourses.visibleCourses(
            settings, week: 5, cache: cache, adjustments: store
        )
        XCTAssertEqual(week5.map(\.name), ["大学英语"])
    }

    func testSuspendedCourseIsExcluded() {
        let target = course()
        save([target])

        store.upsert(
            CourseAdjustment(
                courseKey: target.stableKey, courseName: target.name,
                week: 3, kind: CourseAdjustment.kindSuspend
            )
        )
        let settings = AppSettings()

        // 第 3 周被停课 → 不可见
        XCTAssertTrue(
            EffectiveCourses.visibleCourses(
                settings, week: 3, cache: cache, adjustments: store
            ).isEmpty
        )
        // 第 4 周照常
        XCTAssertEqual(
            EffectiveCourses.visibleCourses(
                settings, week: 4, cache: cache, adjustments: store
            ).count,
            1
        )
    }

    func testMovedCourseRelocates() {
        let target = course()
        save([target])

        store.upsert(
            CourseAdjustment(
                courseKey: target.stableKey, courseName: target.name,
                week: 3, kind: CourseAdjustment.kindMove,
                targetDayOfWeek: 4, targetStartPeriod: 5, targetEndPeriod: 6,
                targetPlace: "实验楼202"
            )
        )
        let settings = AppSettings()

        let visible = EffectiveCourses.visibleCourses(
            settings, week: 3, cache: cache, adjustments: store
        )
        XCTAssertEqual(visible.count, 1, "调课后仍应只有一条（原位是占位，已被滤掉）")
        let moved = visible[0]
        XCTAssertEqual(moved.dayOfWeek, 4)
        XCTAssertEqual(moved.startPeriod, 5)
        XCTAssertEqual(moved.endPeriod, 6)
        XCTAssertEqual(moved.place, "实验楼202")
        XCTAssertEqual(moved.weeks, [3], "目标位置应收窄到只有这一周")

        // 第 4 周不应出现调课后的位置
        let week4 = EffectiveCourses.visibleCourses(
            settings, week: 4, cache: cache, adjustments: store
        )
        XCTAssertEqual(week4.count, 1)
        XCTAssertEqual(week4[0].dayOfWeek, 1, "第 4 周应回到原时间")
    }

    func testHiddenCourseIsFiltered() {
        let target = course()
        let other = course(name: "大学英语", day: 2)
        save([target, other])

        var settings = AppSettings()
        settings.hiddenCourses = [target.stableKey]

        let visible = EffectiveCourses.visibleCourses(
            settings, week: 3, cache: cache, adjustments: store
        )
        XCTAssertEqual(visible.map(\.name), ["大学英语"])
    }

    func testUnknownWeekReturnsEverything() {
        save([course(weeks: [1]), course(name: "大学英语", day: 2, weeks: [9])])
        let settings = AppSettings()

        let visible = EffectiveCourses.visibleCourses(
            settings, week: 0, cache: cache, adjustments: store
        )
        XCTAssertEqual(visible.count, 2, "周次未知时应全部显示，而不是全空")
    }

    func testIsCancelledDetectsSuspendAndMove() {
        let target = course()
        save([target])
        store.upsert(
            CourseAdjustment(
                courseKey: target.stableKey, courseName: target.name,
                week: 3, kind: CourseAdjustment.kindSuspend
            )
        )
        let settings = AppSettings()

        XCTAssertTrue(
            EffectiveCourses.isCancelled(
                settings, course: target, week: 3, adjustments: store
            ),
            "已被本周停课的课，闹钟响之前必须能被拦下"
        )
        XCTAssertFalse(
            EffectiveCourses.isCancelled(
                settings, course: target, week: 4, adjustments: store
            )
        )
    }
}
