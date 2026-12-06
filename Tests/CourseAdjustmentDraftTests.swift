import XCTest
@testable import SchedR

/// 调课 / 停课：表单校验、规则构造、以及「列表内存态」版本与磁盘版本结果一致。
///
/// 这块逻辑以前只有读路径（`applyAdjustments` 有测试），没有创建入口。
/// 现在补了 `CourseAdjustmentDraft`，这里验证它产出的规则确实能被叠加逻辑识别。
final class CourseAdjustmentDraftTests: XCTestCase {

    private let course = CourseBlock(
        name: "高等数学", place: "明理楼101", teacher: "李四", campus: "",
        dayOfWeek: 3, startPeriod: 1, endPeriod: 2,
        weeks: Array(1...16), weeksText: "1-16周"
    )

    private func fixedNow() -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 9
        components.day = 21
        return Calendar.current.date(from: components)!
    }

    // MARK: - 校验

    func testSuspendNeedsOnlyWeek() throws {
        var draft = CourseAdjustmentDraft()
        draft.kind = .suspend
        draft.week = 5

        XCTAssertNoThrow(try draft.validate())
        let item = try draft.build(course: course, now: fixedNow())
        XCTAssertEqual(item.kind, CourseAdjustment.kindSuspend)
        XCTAssertEqual(item.week, 5)
        XCTAssertEqual(item.courseKey, course.stableKey)
        XCTAssertEqual(item.courseName, "高等数学")
        XCTAssertEqual(item.targetDayOfWeek, 0, "停课不需要目标时间")
    }

    func testRejectsBadWeek() {
        var draft = CourseAdjustmentDraft()
        draft.week = 0
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? CourseAdjustmentDraft.ValidationError, .badWeek)
        }
    }

    func testMoveRequiresValidDay() {
        var draft = CourseAdjustmentDraft()
        draft.kind = .move
        draft.week = 3
        draft.targetDay = 0
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? CourseAdjustmentDraft.ValidationError, .badDay)
        }
    }

    func testMoveRequiresOrderedPeriods() {
        var draft = CourseAdjustmentDraft()
        draft.kind = .move
        draft.week = 3
        draft.targetDay = 5
        draft.targetStartPeriod = 6
        draft.targetEndPeriod = 4
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? CourseAdjustmentDraft.ValidationError, .badPeriods)
        }
    }

    // MARK: - 构造

    func testMoveBuild() throws {
        var draft = CourseAdjustmentDraft()
        draft.kind = .move
        draft.week = 7
        draft.targetDay = 5
        draft.targetStartPeriod = 6
        draft.targetEndPeriod = 7
        draft.targetPlace = "  实验楼202  "
        draft.note = "  老师出差  "

        let item = try draft.build(course: course, now: fixedNow())
        XCTAssertEqual(item.kind, CourseAdjustment.kindMove)
        XCTAssertEqual(item.targetDayOfWeek, 5)
        XCTAssertEqual(item.targetStartPeriod, 6)
        XCTAssertEqual(item.targetEndPeriod, 7)
        XCTAssertEqual(item.targetPlace, "实验楼202", "首尾空白应裁掉")
        XCTAssertEqual(item.note, "老师出差")
        XCTAssertGreaterThan(item.createdAt, 0)
    }

    func testSuspendIgnoresTargetFields() throws {
        var draft = CourseAdjustmentDraft()
        draft.kind = .suspend
        draft.week = 7
        draft.targetDay = 5
        draft.targetStartPeriod = 6
        draft.targetEndPeriod = 7
        draft.targetPlace = "不该保留"
        let item = try draft.build(course: course, now: fixedNow())
        XCTAssertEqual(item.targetDayOfWeek, 0)
        XCTAssertEqual(item.targetPlace, "", "停课不该带上目标地点")
    }

    func testDraftRoundTrip() throws {
        var draft = CourseAdjustmentDraft()
        draft.kind = .move
        draft.week = 9
        draft.targetDay = 2
        draft.targetStartPeriod = 3
        draft.targetEndPeriod = 4
        draft.targetPlace = "外语楼201"
        draft.note = "换教室"

        let item = try draft.build(course: course, now: fixedNow())
        let restored = CourseAdjustmentDraft.from(item)
        XCTAssertEqual(try restored.build(course: course, now: fixedNow()), item)
    }

    // MARK: - 与叠加逻辑联动

    func testSuspendRuleActuallyHidesCourse() throws {
        var draft = CourseAdjustmentDraft()
        draft.kind = .suspend
        draft.week = 3
        let item = try draft.build(course: course, now: fixedNow())

        let settings = AppSettings()
        let visible = EffectiveCourses.visibleCourses(
            settings, courses: [course], week: 3, adjustments: [item]
        )
        XCTAssertTrue(visible.isEmpty, "停课后这一周不该再出现这门课")

        // 其他周不受影响
        let otherWeek = EffectiveCourses.visibleCourses(
            settings, courses: [course], week: 4, adjustments: [item]
        )
        XCTAssertEqual(otherWeek.count, 1)
    }

    func testMoveRuleActuallyRelocatesCourse() throws {
        var draft = CourseAdjustmentDraft()
        draft.kind = .move
        draft.week = 3
        draft.targetDay = 5
        draft.targetStartPeriod = 6
        draft.targetEndPeriod = 7
        let item = try draft.build(course: course, now: fixedNow())

        let visible = EffectiveCourses.visibleCourses(
            AppSettings(), courses: [course], week: 3, adjustments: [item]
        )
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible.first?.dayOfWeek, 5)
        XCTAssertEqual(visible.first?.startPeriod, 6)
    }

    /// 内存态版本与磁盘版本必须给出同样结果，否则「详情页写进去、课表页读不出来」
    func testMemoryAndDiskVersionsAgree() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-adj-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = CourseAdjustmentStore(directory: directory)
        var draft = CourseAdjustmentDraft()
        draft.kind = .suspend
        draft.week = 3
        let item = try draft.build(course: course, now: fixedNow())
        store.upsert(item)

        let fromDisk = EffectiveCourses.visibleCourses(
            AppSettings(), courses: [course], week: 3, adjustments: store
        )
        let fromMemory = EffectiveCourses.visibleCourses(
            AppSettings(), courses: [course], week: 3, adjustments: store.load()
        )
        XCTAssertEqual(fromDisk, fromMemory)
        XCTAssertTrue(fromDisk.isEmpty)
    }
}
