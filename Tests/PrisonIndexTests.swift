import XCTest
@testable import SchedR

/// 课程坐牢指数。默认作息：第 1 节 08:00–08:40 … 第 10 节 19:30–20:10；
/// 由作息表反推的午休窗口是 11:50–14:30（160 分钟）。
final class PrisonIndexTests: XCTestCase {

    private let periods = defaultPeriodTimes()

    private func course(
        _ name: String = "课", day: Int = 1, start: Int, end: Int,
        weeks: [Int] = Array(1...16)
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "", teacher: "", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: weeks, weeksText: ""
        )
    }

    // MARK: - 时长文案

    func testDurationText() {
        XCTAssertEqual(PrisonIndexCalculator.durationText(0), "0 分钟")
        XCTAssertEqual(PrisonIndexCalculator.durationText(45), "45 分钟")
        XCTAssertEqual(PrisonIndexCalculator.durationText(60), "1 小时")
        XCTAssertEqual(PrisonIndexCalculator.durationText(410), "6 小时 50 分")
        XCTAssertEqual(PrisonIndexCalculator.durationText(-5), "0 分钟")
    }

    // MARK: - 空周

    func testEmptyWeekIsFree() {
        let index = PrisonIndexCalculator.compute(
            courses: [], week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.score, 0)
        XCTAssertEqual(index.level, "自由人")
        XCTAssertEqual(index.dayFlags, Array(repeating: PrisonIndex.dayFree, count: 5))
        XCTAssertEqual(index.maxContinuousText, "0 分钟")
        XCTAssertNil(index.maxContinuousDay)
    }

    // MARK: - 单门课不构成连堂

    func testTwoPeriodsIsNotChain() {
        let index = PrisonIndexCalculator.compute(
            courses: [course(day: 1, start: 1, end: 2)],
            week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.chain4Count, 0)
        XCTAssertEqual(index.maxContinuousMinutes, 85, "08:00–09:25")
        XCTAssertEqual(index.maxContinuousPeriods, 2)
        XCTAssertEqual(index.amPrisonDays, 0)
        XCTAssertEqual(index.dayFlags.first, PrisonIndex.dayBusy)
        XCTAssertEqual(index.level, "自由人")
    }

    // MARK: - 一堂四连

    func testFourContiguousPeriodsCountOnce() {
        let index = PrisonIndexCalculator.compute(
            courses: [course(day: 1, start: 1, end: 4)],
            week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.chain4Count, 1, "1-4 节算一段连堂")
        XCTAssertEqual(index.maxContinuousMinutes, 185, "08:00–11:05")
        XCTAssertEqual(index.maxContinuousPeriods, 4)
        XCTAssertEqual(index.amPrisonDays, 1)
        XCTAssertEqual(index.pmPrisonDays, 0)
        XCTAssertEqual(index.fullPrisonDays, 0)
        XCTAssertEqual(index.dayFlags.first, PrisonIndex.dayAm)
        XCTAssertEqual(index.level, "取保候审", "33 分左右，落在 32–51 区间")
        XCTAssertTrue(index.roast.contains("焊死"), "实际：\(index.roast)")
    }

    // MARK: - 上午下午双坐牢

    func testFullDayPrison() {
        let courses = [
            course(day: 1, start: 1, end: 4),
            course(day: 1, start: 6, end: 9),
        ]
        let index = PrisonIndexCalculator.compute(
            courses: courses, week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.chain4Count, 2)
        XCTAssertEqual(index.amPrisonDays, 1)
        XCTAssertEqual(index.pmPrisonDays, 1)
        XCTAssertEqual(index.fullPrisonDays, 1)
        XCTAssertEqual(index.dayFlags.first, PrisonIndex.dayFull)
        XCTAssertEqual(index.score, 43, "连堂 33.3×0.4 + 时长 63.3×0.35 + 天数 33.3×0.25")
        XCTAssertTrue(index.roast.contains("两头封死"), "实际：\(index.roast)")
    }

    // MARK: - 午休扣除

    func testLunchBreakIsExcludedFromDuration() {
        // 1-9 节连排：08:00–17:30 共 570 分钟，扣掉 11:50–14:30 的 160 分钟
        let index = PrisonIndexCalculator.compute(
            courses: [course(day: 1, start: 1, end: 9)],
            week: 3, periodTimes: periods, weekDays: 1
        )
        XCTAssertEqual(index.maxContinuousMinutes, 410, "570 - 160")
        XCTAssertEqual(index.maxContinuousText, "6 小时 50 分")
        XCTAssertEqual(index.amPrisonDays, 1)
        XCTAssertEqual(index.pmPrisonDays, 1)
        XCTAssertEqual(index.fullPrisonDays, 1)
    }

    // MARK: - 边界

    func testCoursesOutsideWeekAreIgnored() {
        let other = course(day: 1, start: 1, end: 4, weeks: [1, 2])
        let index = PrisonIndexCalculator.compute(
            courses: [other], week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.chain4Count, 0)
        XCTAssertEqual(index.level, "自由人")
    }

    func testWeekDaysIsClamped() {
        XCTAssertEqual(
            PrisonIndexCalculator.compute(
                courses: [], week: 1, periodTimes: periods, weekDays: 0
            ).dayFlags.count,
            1
        )
        XCTAssertEqual(
            PrisonIndexCalculator.compute(
                courses: [], week: 1, periodTimes: periods, weekDays: 9
            ).dayFlags.count,
            7
        )
    }

    func testNonAdjacentCoursesAreSeparateSegments() {
        // 1-2 与 4-5 之间隔了第 3 节，不算一段
        let courses = [
            course(day: 1, start: 1, end: 2),
            course(day: 1, start: 4, end: 5),
        ]
        let index = PrisonIndexCalculator.compute(
            courses: courses, week: 3, periodTimes: periods, weekDays: 1
        )
        XCTAssertEqual(index.chain4Count, 0)
        XCTAssertEqual(index.dayFlags.first, PrisonIndex.dayBusy)
    }

    func testAdjacentCoursesMergeIntoSegment() {
        // 1-2 与 3-4 紧邻 → 合成 1-4 一段
        let courses = [
            course(day: 1, start: 1, end: 2),
            course(day: 1, start: 3, end: 4),
        ]
        let index = PrisonIndexCalculator.compute(
            courses: courses, week: 3, periodTimes: periods, weekDays: 1
        )
        XCTAssertEqual(index.chain4Count, 1)
        XCTAssertEqual(index.maxContinuousPeriods, 4)
    }
}
