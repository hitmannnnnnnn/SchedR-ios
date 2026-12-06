import XCTest
@testable import SchedR

/// 四六级倒计时：已知考期优先、规则兜底、文案边界。
///
/// 日期期望值全部用 Python 的 `datetime` 独立算过（第三个周六 与 天数差），
/// 不是照抄实现的输出。
final class CetCountdownTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var components = DateComponents()
        components.year = y
        components.month = m
        components.day = d
        components.hour = 12      // 中午，避免时区把日期推到前后一天
        return calendar.date(from: components)!
    }

    // MARK: - 第三个周六（通用规则）

    func testThirdSaturday() throws {
        // Python 交叉验证过的结果
        XCTAssertEqual(dayText(CetCountdown.thirdSaturday(year: 2026, month: 6, calendar: calendar)),
                       "2026-06-20")
        XCTAssertEqual(dayText(CetCountdown.thirdSaturday(year: 2026, month: 12, calendar: calendar)),
                       "2026-12-19")
        XCTAssertEqual(dayText(CetCountdown.thirdSaturday(year: 2027, month: 6, calendar: calendar)),
                       "2027-06-19")
        XCTAssertEqual(dayText(CetCountdown.thirdSaturday(year: 2027, month: 12, calendar: calendar)),
                       "2027-12-18")
    }

    private func dayText(_ date: Date?) -> String {
        guard let date else { return "nil" }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d",
                      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: - 已知考期优先于规则

    func testKnownDateWinsOverRule() {
        // 2026-12 的官方日期是 12-12，而规则会算成 12-19 —— 必须用已知值
        let (target, confirmed) = CetCountdown.nextExamDate(
            today: date(2026, 9, 1), calendar: calendar
        )
        XCTAssertEqual(dayText(target), "2026-12-12")
        XCTAssertTrue(confirmed)
    }

    func testKnownTableIsMarkedConfirmed() {
        XCTAssertEqual(
            dayText(CetCountdown.nextExamDate(today: date(2026, 1, 1), calendar: calendar).date),
            "2026-12-12"
        )
        // 过了 12-12 就滚到 2027-06-19（这一场与规则一致）
        XCTAssertEqual(
            dayText(CetCountdown.nextExamDate(today: date(2026, 12, 13), calendar: calendar).date),
            "2027-06-19"
        )
    }

    // MARK: - 规则兜底

    func testFallsBackToRuleAfterKnownDates() {
        let (target, confirmed) = CetCountdown.nextExamDate(
            today: date(2027, 7, 1), calendar: calendar
        )
        XCTAssertEqual(dayText(target), "2027-12-18", "已知表用完后按规则推算")
        XCTAssertFalse(confirmed, "规则推算的日期不该标成官方确认")
    }

    // MARK: - 覆盖（用户手填）

    func testOverrideTakesPriority() {
        let (target, _) = CetCountdown.nextExamDate(
            today: date(2026, 1, 1), override: date(2026, 5, 1), calendar: calendar
        )
        XCTAssertEqual(dayText(target), "2026-05-01")
    }

    func testPastOverrideIsIgnored() {
        let (target, _) = CetCountdown.nextExamDate(
            today: date(2026, 9, 1), override: date(2026, 1, 1), calendar: calendar
        )
        XCTAssertEqual(dayText(target), "2026-12-12", "过去的覆盖日期应被忽略")
    }

    // MARK: - 天数与文案

    func testDaysCount() {
        let result = CetCountdown.compute(today: date(2026, 1, 1), calendar: calendar)
        XCTAssertEqual(result.days, 345, "2026-01-01 → 2026-12-12")
        XCTAssertEqual(result.headline, "345")

        let later = CetCountdown.compute(today: date(2026, 12, 13), calendar: calendar)
        XCTAssertEqual(later.days, 188, "2026-12-13 → 2027-06-19")
    }

    func testExamDayAndDayBefore() {
        let examDay = CetCountdown.compute(today: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(examDay.days, 0)
        XCTAssertEqual(examDay.headline, "今天考试")
        XCTAssertTrue(examDay.subtitle.contains("12 月 12 日"))
        XCTAssertTrue(examDay.subtitle.contains("加油"))

        let dayBefore = CetCountdown.compute(today: date(2026, 12, 11), calendar: calendar)
        XCTAssertEqual(dayBefore.days, 1)
        XCTAssertEqual(dayBefore.headline, "明天考试")
        XCTAssertTrue(dayBefore.subtitle.contains("稳住"))
    }

    /// 副行不能出现「天后」：主行已经是「20 天」，否则读成「20 天 天后」
    func testSubtitleDoesNotRepeatUnit() {
        for days in [0, 1, 2, 100] {
            let text = CetCountdown.subtitle(
                days: days, target: date(2026, 12, 12), calendar: calendar
            )
            XCTAssertFalse(text.contains("天后"), "第 \(days) 天的副行：\(text)")
        }
    }

    func testHeadlineBoundaries() {
        XCTAssertEqual(CetCountdown.headline(days: 0), "今天考试")
        XCTAssertEqual(CetCountdown.headline(days: 1), "明天考试")
        XCTAssertEqual(CetCountdown.headline(days: 2), "2")
        XCTAssertEqual(CetCountdown.headline(days: -1), "已结束")
    }

    // MARK: - 边界

    func testSameDayIsZeroNotOne() {
        XCTAssertEqual(
            CetCountdown.daysBetween(date(2026, 12, 12), date(2026, 12, 12), calendar: calendar),
            0
        )
    }

    func testDaysAcrossYearBoundary() {
        XCTAssertEqual(
            CetCountdown.daysBetween(date(2026, 12, 31), date(2027, 1, 1), calendar: calendar),
            1
        )
    }

    func testKnownDatesAreAscending() {
        let values = CetCountdown.knownDates
        for (a, b) in zip(values, values.dropFirst()) {
            XCTAssertTrue(a.year < b.year || (a.year == b.year && a.month < b.month),
                          "已知考期必须升序，否则「取最近一场」会取错")
        }
    }
}
