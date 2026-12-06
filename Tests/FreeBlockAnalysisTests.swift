import XCTest
@testable import SchedR

/// 空闲时间块分析。
///
/// 窗口取 `defaultPeriodTimes()` 的 08:00–20:10（480–1210 分钟）。
final class FreeBlockAnalysisTests: XCTestCase {

    /// 固定作息（08:00 起的老默认表）。
    ///
    /// 这几个测试验的是**算法**（时长/连堂/空闲块），不该跟着学校预设漂移 ——
    /// 之前它们直接用 defaultPeriodTimes()，改成天津工业大学真实作息后
    /// 所有期望值都得跟着重算，测试就变成了「默认表的快照」而不是算法验证。
    private let periods: [PeriodTime] = [
        PeriodTime(period: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 40),
        PeriodTime(period: 2, startHour: 8, startMinute: 45, endHour: 9, endMinute: 25),
        PeriodTime(period: 3, startHour: 9, startMinute: 35, endHour: 10, endMinute: 15),
        PeriodTime(period: 4, startHour: 10, startMinute: 25, endHour: 11, endMinute: 5),
        PeriodTime(period: 5, startHour: 11, startMinute: 10, endHour: 11, endMinute: 50),
        PeriodTime(period: 6, startHour: 14, startMinute: 30, endHour: 15, endMinute: 10),
        PeriodTime(period: 7, startHour: 15, startMinute: 15, endHour: 15, endMinute: 55),
        PeriodTime(period: 8, startHour: 16, startMinute: 5, endHour: 16, endMinute: 45),
        PeriodTime(period: 9, startHour: 16, startMinute: 50, endHour: 17, endMinute: 30),
        PeriodTime(period: 10, startHour: 19, startMinute: 30, endHour: 20, endMinute: 10),
    ]

    private func course(_ name: String = "课", day: Int = 1, start: Int = 1, end: Int = 2)
        -> CourseBlock {
        CourseBlock(
            name: name, place: "", teacher: "", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: Array(1...16), weeksText: ""
        )
    }

    // MARK: - 分类阈值

    func testCategoryThresholds() {
        XCTAssertEqual(FreeBlockCalculator.category(forMinutes: 30), FreeBlock.frag,
                       "正好 30 分钟算碎片")
        XCTAssertEqual(FreeBlockCalculator.category(forMinutes: 31), FreeBlock.short)
        XCTAssertEqual(FreeBlockCalculator.category(forMinutes: 120), FreeBlock.short,
                       "正好 2 小时算短空闲")
        XCTAssertEqual(FreeBlockCalculator.category(forMinutes: 121), FreeBlock.big)
        XCTAssertEqual(FreeBlockCalculator.category(forMinutes: 0), FreeBlock.frag)
    }

    // MARK: - 标注

    func testNoonTagWins() {
        // 11:00–15:00 与 12–14 点相交，即使是大段也先标午休
        let block = FreeBlockCalculator.makeBlock(day: 1, startMin: 11 * 60, endMin: 15 * 60)
        XCTAssertEqual(block.tag, "适合午休")
        XCTAssertEqual(block.category, FreeBlock.big)
    }

    func testMorningBigBlockSuggestsStudy() {
        // 08:00–10:30 = 150 分钟，才够「大段」（>120；正好 120 属于短空闲）
        let block = FreeBlockCalculator.makeBlock(day: 1, startMin: 8 * 60, endMin: 10 * 60 + 30)
        XCTAssertEqual(block.category, FreeBlock.big)
        XCTAssertEqual(block.tag, "适合自习")
    }

    func testAfternoonBigBlockSuggestsGoingOut() {
        let block = FreeBlockCalculator.makeBlock(day: 1, startMin: 15 * 60, endMin: 18 * 60)
        XCTAssertEqual(block.tag, "适合外出")
    }

    func testShortBlockHasNoTag() {
        let block = FreeBlockCalculator.makeBlock(day: 1, startMin: 8 * 60, endMin: 9 * 60)
        XCTAssertEqual(block.category, FreeBlock.short)
        XCTAssertNil(block.tag)
    }

    // MARK: - 整周分析

    func testFullWeekWithoutCourses() {
        let result = FreeBlockCalculator.analyze(
            courses: [], week: 3, periodTimes: periods, weekDays: 5
        )

        XCTAssertEqual(result.dayWindowStart, 480, "08:00")
        XCTAssertEqual(result.dayWindowEnd, 1210, "20:10")
        XCTAssertEqual(result.blocks.count, 5, "每天一整块")
        XCTAssertEqual(result.totalFreeMinutes, 730 * 5)
        XCTAssertEqual(result.avgFreeMinutes, 730)
        XCTAssertEqual(result.bigCount, 5)
        XCTAssertEqual(result.blocks.first?.tag, "适合午休", "整段覆盖中午")
    }

    func testCourseCarvesOutFreeBlock() {
        // 周一 1-2 节（08:00–09:25）
        let result = FreeBlockCalculator.analyze(
            courses: [course(day: 1, start: 1, end: 2)],
            week: 3, periodTimes: periods, weekDays: 1
        )

        XCTAssertEqual(result.blocks.count, 1)
        XCTAssertEqual(result.blocks.first?.startMin, 565, "09:25")
        XCTAssertEqual(result.blocks.first?.endMin, 1210)
        XCTAssertEqual(result.blocks.first?.minutes, 645)
        XCTAssertEqual(result.totalFreeMinutes, 645)
    }

    func testFullDayCourseLeavesNoFreeBlock() {
        let result = FreeBlockCalculator.analyze(
            courses: [course(day: 1, start: 1, end: 10)],
            week: 3, periodTimes: periods, weekDays: 1
        )
        XCTAssertTrue(result.blocks.isEmpty)
        XCTAssertEqual(result.totalFreeMinutes, 0)
    }

    func testCourseNotInWeekIsIgnored() {
        var other = course(day: 1, start: 1, end: 10)
        other.weeks = [1, 2]
        let result = FreeBlockCalculator.analyze(
            courses: [other], week: 3, periodTimes: periods, weekDays: 1
        )
        XCTAssertEqual(result.blocks.count, 1, "第 3 周不上这门课，整天都空闲")
        XCTAssertEqual(result.totalFreeMinutes, 730)
    }

    func testBusyBlocksMergeWithCourses() {
        // 课程 1-2（08:00–09:25），事务 10:00–12:00
        let busy = BusyBlock(id: 1, title: "实验", dayOfWeek: 1, startMin: 600, endMin: 720)
        let result = FreeBlockCalculator.analyze(
            courses: [course(day: 1, start: 1, end: 2)],
            week: 3, periodTimes: periods, weekDays: 1, busyBlocks: [busy]
        )

        XCTAssertEqual(result.blocks.count, 2, "被事务切成两段")
        XCTAssertEqual(result.blocks[0].startMin, 565)
        XCTAssertEqual(result.blocks[0].endMin, 600, "09:25–10:00")
        XCTAssertEqual(result.blocks[1].startMin, 720)
        XCTAssertEqual(result.blocks[1].endMin, 1210)
    }

    func testAdjacentIntervalsAreMerged() {
        // 课程 1-2 结束 09:25，事务从 09:25 开始 → 应合并，中间不留 0 分钟空隙
        let busy = BusyBlock(id: 1, title: "会", dayOfWeek: 1, startMin: 565, endMin: 600)
        let result = FreeBlockCalculator.analyze(
            courses: [course(day: 1, start: 1, end: 2)],
            week: 3, periodTimes: periods, weekDays: 1, busyBlocks: [busy]
        )
        XCTAssertEqual(result.blocks.count, 1)
        XCTAssertEqual(result.blocks.first?.startMin, 600)
    }

    func testWeekDaysIsClamped() {
        XCTAssertEqual(
            FreeBlockCalculator.analyze(
                courses: [], week: 1, periodTimes: periods, weekDays: 0
            ).blocks.count,
            1, "下限夹到 1"
        )
        XCTAssertEqual(
            FreeBlockCalculator.analyze(
                courses: [], week: 1, periodTimes: periods, weekDays: 9
            ).blocks.count,
            7, "上限夹到 7"
        )
    }

    func testEmptyPeriodTimesReturnsEmpty() {
        let result = FreeBlockCalculator.analyze(
            courses: [], week: 1, periodTimes: [], weekDays: 5
        )
        XCTAssertEqual(result, .empty)
    }

    // MARK: - 节次取时

    func testPeriodLookupByFieldNotIndex() {
        // 节次从 3 开始编号时，下标取法会算错；按字段查才对
        let shifted = [
            PeriodTime(period: 3, startHour: 9, startMinute: 0, endHour: 9, endMinute: 40),
            PeriodTime(period: 4, startHour: 9, startMinute: 50, endHour: 10, endMinute: 30),
        ]
        XCTAssertEqual(FreeBlockCalculator.periodStartMin(shifted, period: 3), 9 * 60)
        XCTAssertEqual(FreeBlockCalculator.periodEndMin(shifted, period: 4), 10 * 60 + 30)
        XCTAssertEqual(FreeBlockCalculator.periodStartMin(shifted, period: 99), 0, "找不到返回 0")
    }
}
