import XCTest
@testable import SchedR

/// 手动课程：表单校验、模型转换、单双周展开；以及隐藏/恢复。
final class CustomCourseDraftTests: XCTestCase {

    // MARK: - 校验

    func testValidateAcceptsGoodInput() throws {
        var draft = CustomCourseDraft()
        draft.name = "  高等数学  "
        XCTAssertNoThrow(try draft.validate())

        let course = try draft.build()
        XCTAssertEqual(course.name, "高等数学", "首尾空白应被裁掉")
    }

    func testValidateRejectsEmptyName() {
        var draft = CustomCourseDraft()
        draft.name = "   "
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? CustomCourseDraft.ValidationError, .emptyName)
        }
    }

    func testValidateRejectsBadPeriodRange() {
        var draft = CustomCourseDraft()
        draft.name = "课"
        draft.startPeriod = 5
        draft.endPeriod = 3
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? CustomCourseDraft.ValidationError, .badPeriodRange)
        }
    }

    func testValidateRejectsBadWeekRange() {
        var draft = CustomCourseDraft()
        draft.name = "课"
        draft.startWeek = 10
        draft.endWeek = 2
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? CustomCourseDraft.ValidationError, .badWeekRange)
        }
    }

    // MARK: - 重复模式

    func testRepeatModeMapsToFlags() throws {
        var draft = CustomCourseDraft()
        draft.name = "课"

        draft.repeatMode = .every
        var course = try draft.build()
        XCTAssertFalse(course.oddOnly)
        XCTAssertFalse(course.evenOnly)

        draft.repeatMode = .odd
        course = try draft.build()
        XCTAssertTrue(course.oddOnly)
        XCTAssertFalse(course.evenOnly)

        draft.repeatMode = .even
        course = try draft.build()
        XCTAssertTrue(course.evenOnly)
        XCTAssertFalse(course.oddOnly)
    }

    // MARK: - 周次展开（CustomCourse.toCourseBlock）

    func testEveryWeekExpandsFullRange() {
        let course = CustomCourse(
            name: "课", dayOfWeek: 1, startPeriod: 1, endPeriod: 2,
            startWeek: 1, endWeek: 4
        )
        XCTAssertEqual(course.toCourseBlock().weeks, [1, 2, 3, 4])
    }

    func testOddOnlyExpandsOddWeeks() {
        let course = CustomCourse(
            name: "课", dayOfWeek: 1, startPeriod: 1, endPeriod: 2,
            startWeek: 1, endWeek: 8, oddOnly: true
        )
        XCTAssertEqual(course.toCourseBlock().weeks, [1, 3, 5, 7])
    }

    func testEvenOnlyExpandsEvenWeeks() {
        let course = CustomCourse(
            name: "课", dayOfWeek: 1, startPeriod: 1, endPeriod: 2,
            startWeek: 1, endWeek: 8, evenOnly: true
        )
        XCTAssertEqual(course.toCourseBlock().weeks, [2, 4, 6, 8])
    }

    func testOddWinsWhenBothFlagsSet() {
        // 上游用 if/else if：oddOnly 优先
        let course = CustomCourse(
            name: "课", dayOfWeek: 1, startPeriod: 1, endPeriod: 2,
            startWeek: 1, endWeek: 6, oddOnly: true, evenOnly: true
        )
        XCTAssertEqual(course.toCourseBlock().weeks, [1, 3, 5])
    }

    func testReversedWeekRangeProducesNoWeeks() {
        let course = CustomCourse(
            name: "课", dayOfWeek: 1, startPeriod: 1, endPeriod: 2,
            startWeek: 10, endWeek: 2
        )
        XCTAssertTrue(course.toCourseBlock().weeks.isEmpty, "起止颠倒时不应崩，也不应瞎给周次")
    }

    func testToCourseBlockKeepsOtherFields() {
        let course = CustomCourse(
            name: "自习", place: "图书馆", teacher: "—",
            dayOfWeek: 3, startPeriod: 5, endPeriod: 6,
            startWeek: 1, endWeek: 16
        )
        let block = course.toCourseBlock()
        XCTAssertEqual(block.name, "自习")
        XCTAssertEqual(block.place, "图书馆")
        XCTAssertEqual(block.dayOfWeek, 3)
        XCTAssertEqual(block.startPeriod, 5)
        XCTAssertEqual(block.endPeriod, 6)
        XCTAssertEqual(block.campus, "", "手动课没有校区")
    }

    // MARK: - 隐藏 / 恢复

    func testToggleHidden() {
        let course = CourseBlock(
            name: "课", place: "", teacher: "", campus: "",
            dayOfWeek: 1, startPeriod: 1, endPeriod: 2, weeks: [1], weeksText: ""
        )
        var hidden: Set<String> = []

        hidden = CourseVisibility.toggle(hidden, course: course)
        XCTAssertTrue(CourseVisibility.isHidden(hidden, course: course))

        hidden = CourseVisibility.toggle(hidden, course: course)
        XCTAssertFalse(CourseVisibility.isHidden(hidden, course: course))
    }

    func testResolveNamesMapsKeysToCourseNames() {
        let course = CourseBlock(
            name: "高等数学", place: "", teacher: "李四", campus: "",
            dayOfWeek: 1, startPeriod: 1, endPeriod: 2, weeks: [1], weeksText: "",
            className: "班1"
        )
        let resolved = CourseVisibility.resolveNames([course.stableKey], courses: [course])
        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved[0].name, "高等数学")
    }

    func testResolveNamesKeepsOrphansVisible() {
        // 课表里已经没有这门课了（换学期 / 重新同步），隐藏项不能凭空消失
        let resolved = CourseVisibility.resolveNames(["根本不存在的键"], courses: [])
        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved[0].name, "", "名字解析不到时留空，由界面显示「已失效」")
        XCTAssertEqual(resolved[0].key, "根本不存在的键")
    }

    func testDraftRoundTripFromCourse() throws {
        let course = CustomCourse(
            name: "体育", place: "体育馆", teacher: "赵六",
            dayOfWeek: 2, startPeriod: 3, endPeriod: 4,
            startWeek: 2, endWeek: 15, evenOnly: true
        )
        let draft = CustomCourseDraft.from(course)
        XCTAssertEqual(draft.repeatMode, .even)
        XCTAssertEqual(try draft.build(), course)
    }
}
