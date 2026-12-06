import XCTest
@testable import SchedR

/// 作息健康指数。默认作息：第 1 节 08:00–08:40 … 第 10 节 19:30–20:10。
final class HealthIndexTests: XCTestCase {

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

    // MARK: - 边界

    func testEmptyWeekIsVacationMode() {
        let index = HealthIndexCalculator.compute(
            courses: [], week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.score, 100)
        XCTAssertEqual(index.level, "假期模式")
        XCTAssertEqual(index.weekDays, 5)
        XCTAssertEqual(index.breathHalfDays, 10, "没课就是 5×2 个半天全空")
        XCTAssertNil(index.latestEndMin)
        XCTAssertEqual(index.latestEndText, "--:--")
        XCTAssertEqual(index.nightRiskLevel, 0)
    }

    func testWeekDaysIsClamped() {
        XCTAssertEqual(
            HealthIndexCalculator.compute(
                courses: [], week: 1, periodTimes: periods, weekDays: 0
            ).weekDays,
            1
        )
        XCTAssertEqual(
            HealthIndexCalculator.compute(
                courses: [], week: 1, periodTimes: periods, weekDays: 9
            ).weekDays,
            7
        )
    }

    // MARK: - 典型一周

    func testRelaxedWeekScoresFull() {
        // 周一第 3 节 09:35–10:15，5 天制
        let index = HealthIndexCalculator.compute(
            courses: [course(day: 1, start: 3, end: 3)],
            week: 3, periodTimes: periods, weekDays: 5
        )

        XCTAssertEqual(index.earlyDays, 0, "09:35 晚于 08:30，不算早八")
        XCTAssertEqual(index.breakfastMissRate, 0)
        XCTAssertEqual(index.breakfastTag, "早餐达人")
        XCTAssertEqual(index.latestEndText, "10:15")
        XCTAssertEqual(index.latestDay, 0, "上游用 0=周一")
        XCTAssertEqual(index.earliestStartText, "09:35")
        XCTAssertEqual(index.nightRiskLevel, 0)
        XCTAssertEqual(index.nightRisk, "低风险")
        XCTAssertEqual(index.breathHalfDays, 9, "周一下午 + 其余 4 天各 2 个半天")
        XCTAssertEqual(index.score, 100)
        XCTAssertEqual(index.level, "作息标兵")
        XCTAssertTrue(index.advice.contains("养生范本"), "实际：\(index.advice)")
    }

    func testOneEarlyClassIsStillFine() {
        // 周一第 1 节 08:00：1/5 天早八 → 20%
        let index = HealthIndexCalculator.compute(
            courses: [course(day: 1, start: 1, end: 1)],
            week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.earlyDays, 1)
        XCTAssertEqual(index.breakfastMissRate, 20, "(100 + 2) / 5 = 20")
        XCTAssertEqual(index.breakfastTag, "早餐达人")
        XCTAssertEqual(index.level, "作息标兵")
    }

    func testManyEarlyClassesDragScore() {
        // 周一、二、三都是第 1 节：3/5 天 → 60%
        let courses = (1...3).map { course(day: $0, start: 1, end: 1) }
        let index = HealthIndexCalculator.compute(
            courses: courses, week: 3, periodTimes: periods, weekDays: 5
        )

        XCTAssertEqual(index.earlyDays, 3)
        XCTAssertEqual(index.breakfastMissRate, 60, "(300 + 2) / 5 = 60")
        XCTAssertEqual(index.breakfastTag, "早餐绝缘体")
        XCTAssertEqual(index.score, 79, "早餐 14.4 + 熬夜 35 + 喘息 30 = 79.4 → 79")
        XCTAssertEqual(index.level, "还算养生")
        XCTAssertTrue(index.advice.contains("3 天早八"), "实际：\(index.advice)")
    }

    func testEveningClassIsMediumRisk() {
        // 周一第 10 节 19:30–20:10
        let index = HealthIndexCalculator.compute(
            courses: [course(day: 1, start: 10, end: 10)],
            week: 3, periodTimes: periods, weekDays: 1
        )
        XCTAssertEqual(index.latestEndText, "20:10")
        XCTAssertEqual(index.nightRiskLevel, 1, "20:00–21:00 为中风险")
        XCTAssertEqual(index.nightRisk, "中风险")
        XCTAssertEqual(index.score, 91, "35 + 26 + 30 = 91")
    }

    func testVeryLateClassIsHighRisk() {
        // 自定义作息：第 1 节 21:00–21:30
        let late = [PeriodTime(period: 1, startHour: 21, startMinute: 0,
                               endHour: 21, endMinute: 30)]
        let index = HealthIndexCalculator.compute(
            courses: [course(day: 1, start: 1, end: 1)],
            week: 3, periodTimes: late, weekDays: 1
        )
        XCTAssertEqual(index.nightRiskLevel, 2)
        XCTAssertEqual(index.nightRisk, "高风险")
        XCTAssertEqual(index.score, 80, "35 + 15.5 + 30 = 80.5 → 80")
        XCTAssertTrue(index.advice.contains("21:30"), "实际：\(index.advice)")
    }

    func testEarlyAndLateCombinedAdvice() {
        // 第 1 节 08:00（早八）+ 第 10 节 21:00–21:30（晚归）
        var custom = periods
        custom[9] = PeriodTime(
            period: 10, startHour: 21, startMinute: 0, endHour: 21, endMinute: 30
        )
        var courses = (1...3).map { course(day: $0, start: 1, end: 1) }
        courses.append(course(day: 4, start: 1, end: 1))
        courses.append(course(day: 5, start: 10, end: 10))

        let index = HealthIndexCalculator.compute(
            courses: courses, week: 3, periodTimes: custom, weekDays: 5
        )
        XCTAssertEqual(index.earlyDays, 4)
        XCTAssertEqual(index.breakfastMissRate, 80, "(400 + 2) / 5 = 80")
        XCTAssertEqual(index.nightRiskLevel, 2, "21:30 下课属高风险")
        XCTAssertTrue(index.advice.contains("别再刷手机"), "实际：\(index.advice)")
    }

    func testPackedDaysTriggerBreathAdvice() {
        // 两天都是 08:45 一节 + 14:30 一节：上午下午都有课，但都不算早八
        let courses = [
            course(day: 1, start: 2, end: 2),
            course(day: 1, start: 6, end: 6),
            course(day: 2, start: 2, end: 2),
            course(day: 2, start: 6, end: 6),
        ]
        let index = HealthIndexCalculator.compute(
            courses: courses, week: 3, periodTimes: periods, weekDays: 2
        )
        XCTAssertEqual(index.earlyDays, 0, "08:45 不算早八，否则会命中早八建议分支")
        XCTAssertEqual(index.breathHalfDays, 0)
        XCTAssertEqual(index.totalHalfDays, 4)
        XCTAssertLessThanOrEqual(index.breathHalfDays, index.weekDays / 2)
        XCTAssertTrue(index.advice.contains("喘气"), "实际：\(index.advice)")
    }

    func testCoursesOutsideWeekAreIgnored() {
        let other = course(day: 1, start: 1, end: 1, weeks: [1, 2])
        let index = HealthIndexCalculator.compute(
            courses: [other], week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.score, 100, "第 3 周不上这门课，等于没课")
        XCTAssertEqual(index.level, "假期模式")
    }

    func testCoursesBeyondWeekDaysAreIgnored() {
        // 5 天制下周六的课不参与统计
        let weekend = course(day: 6, start: 1, end: 1)
        let index = HealthIndexCalculator.compute(
            courses: [weekend], week: 3, periodTimes: periods, weekDays: 5
        )
        XCTAssertEqual(index.earlyDays, 0, "周六不在统计范围内")
        XCTAssertEqual(index.score, 100)
    }

    func testClockText() {
        XCTAssertEqual(HealthIndexCalculator.clockText(8 * 60), "08:00")
        XCTAssertEqual(HealthIndexCalculator.clockText(21 * 60 + 30), "21:30")
        XCTAssertEqual(HealthIndexCalculator.clockText(0), "00:00")
    }
}
