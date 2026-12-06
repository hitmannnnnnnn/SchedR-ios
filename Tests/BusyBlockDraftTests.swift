import XCTest
@testable import SchedR

/// 每周固定事务：校验、转换、时间文本。
final class BusyBlockDraftTests: XCTestCase {

    // MARK: - 校验

    func testValidateAcceptsGoodInput() throws {
        var draft = BusyBlockDraft()
        draft.title = "  组会  "
        draft.startMinute = 14 * 60
        draft.endMinute = 16 * 60

        XCTAssertNoThrow(try draft.validate())
        let block = try draft.build(id: 7)
        XCTAssertEqual(block.title, "组会", "首尾空白应裁掉")
        XCTAssertEqual(block.id, 7)
        XCTAssertEqual(block.startMin, 840)
        XCTAssertEqual(block.endMin, 960)
    }

    func testValidateRejectsEmptyTitle() {
        var draft = BusyBlockDraft()
        draft.title = "   "
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? BusyBlockDraft.ValidationError, .emptyTitle)
        }
    }

    func testValidateRejectsZeroLength() {
        var draft = BusyBlockDraft()
        draft.title = "组会"
        draft.startMinute = 600
        draft.endMinute = 600
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? BusyBlockDraft.ValidationError, .badRange)
        }
    }

    func testValidateRejectsReversedRange() {
        var draft = BusyBlockDraft()
        draft.title = "组会"
        draft.startMinute = 900
        draft.endMinute = 600
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? BusyBlockDraft.ValidationError, .badRange)
        }
    }

    func testValidateRejectsOutOfDayRange() {
        var draft = BusyBlockDraft()
        draft.title = "组会"
        draft.startMinute = 23 * 60
        draft.endMinute = 25 * 60
        XCTAssertThrowsError(try draft.validate()) { error in
            XCTAssertEqual(error as? BusyBlockDraft.ValidationError, .badRange)
        }
    }

    // MARK: - 往返

    func testDraftRoundTrip() throws {
        let block = BusyBlock(id: 3, title: "训练", dayOfWeek: 4, startMin: 1170, endMin: 1230)
        let draft = BusyBlockDraft.from(block)
        XCTAssertEqual(draft.title, "训练")
        XCTAssertEqual(draft.dayOfWeek, 4)
        XCTAssertEqual(draft.startMinute, 1170)
        XCTAssertEqual(try draft.build(id: 3), block)
    }

    // MARK: - 时间文本

    func testMinuteClockText() {
        XCTAssertEqual(MinuteClock.text(0), "00:00")
        XCTAssertEqual(MinuteClock.text(8 * 60), "08:00")
        XCTAssertEqual(MinuteClock.text(21 * 60 + 5), "21:05")
        XCTAssertEqual(MinuteClock.text(1440), "24:00")
        XCTAssertEqual(MinuteClock.text(2000), "24:00", "超出范围要夹住")
    }

    func testMinuteClockParse() {
        XCTAssertEqual(MinuteClock.parse("08:00"), 480)
        XCTAssertEqual(MinuteClock.parse("8:05"), 485)
        XCTAssertEqual(MinuteClock.parse("24:00"), 1440)
        XCTAssertNil(MinuteClock.parse("08:60"), "分钟不能到 60")
        XCTAssertNil(MinuteClock.parse("25:00"), "小时不能超过 24")
        XCTAssertNil(MinuteClock.parse("800"))
        XCTAssertNil(MinuteClock.parse(""))
    }

    // MARK: - 与空闲分析的联动

    func testBusyBlockAffectsFreeAnalysis() {
        let periods = defaultPeriodTimes()
        let course = CourseBlock(
            name: "课", place: "", teacher: "", campus: "",
            dayOfWeek: 1, startPeriod: 1, endPeriod: 2,
            weeks: Array(1...16), weeksText: ""
        )
        // 事务放在 11:00–13:00：课程 1-2 节在本校是 08:20–10:00，
        // 中间空出 10:00–11:00，才能把空闲切成两段。
        // （原来写 600–720 = 10:00–12:00，起点正好等于课程终点，切不出第二段。）
        let busy = BusyBlock(id: 1, title: "组会", dayOfWeek: 1,
                             startMin: 660, endMin: 780)

        let without = FreeBlockCalculator.analyze(
            courses: [course], week: 3, periodTimes: periods, weekDays: 1
        )
        let with = FreeBlockCalculator.analyze(
            courses: [course], week: 3, periodTimes: periods, weekDays: 1,
            busyBlocks: [busy]
        )

        XCTAssertEqual(without.blocks.count, 1)
        XCTAssertEqual(with.blocks.count, 2, "事务会把空闲切成两段")
        XCTAssertLessThan(with.totalFreeMinutes, without.totalFreeMinutes)
    }
}
