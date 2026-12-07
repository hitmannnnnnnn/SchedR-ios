import XCTest
@testable import SchedR

/// 电费趋势的纯逻辑测试。
///
/// 所有读数都是**构造**的合成数据（不是真机抓包）：这里只验证
/// 「相邻读数相减 → 每日用电 → 日均 → 估算」这条链路算得对。
final class PowerTrendTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }()

    /// 2026-12-01 08:00 之类 → 毫秒
    private func millis(_ text: String) -> Int64 {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let date = formatter.date(from: text)!
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private func point(_ text: String, _ kwh: Double, device: String = "DEV-1") -> PowerPoint {
        PowerPoint(at: millis(text), kwh: kwh, deviceCode: device)
    }

    // MARK: - 解析

    func testParseReadingAcceptsPlainAndSuffixedNumbers() {
        XCTAssertEqual(PowerTrend.parseReading("137.78"), 137.78)
        XCTAssertEqual(PowerTrend.parseReading("137.78度"), 137.78)
        XCTAssertEqual(PowerTrend.parseReading(" 41.2 "), 41.2)
        XCTAssertEqual(PowerTrend.parseReading("¥41.2"), 41.2)
    }

    func testParseReadingRejectsMissingValues() {
        // 接口无数据时给的是破折号，绝不能当成 0 度
        XCTAssertNil(PowerTrend.parseReading("—"))
        XCTAssertNil(PowerTrend.parseReading(""))
        XCTAssertNil(PowerTrend.parseReading("   "))
        XCTAssertNil(PowerTrend.parseReading("无"))
    }

    // MARK: - 记录

    func testRecordKeepsOnlyLastReadingOfTheSameDay() {
        let first = PowerTrend.record(
            [], kwh: 50, at: millis("2026-12-01 08:00"), deviceCode: "DEV-1", calendar: calendar
        )
        let second = PowerTrend.record(
            first, kwh: 49.5, at: millis("2026-12-01 20:00"), deviceCode: "DEV-1", calendar: calendar
        )
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second.first?.kwh, 49.5)
        XCTAssertEqual(second.first?.at, millis("2026-12-01 20:00"))
    }

    func testRecordSortsAscendingAndKeepsOtherDevices() {
        let list = [
            point("2026-12-03 08:00", 47),
            point("2026-12-01 08:00", 50),
            point("2026-12-02 08:00", 9, device: "DEV-2"),
        ]
        let result = PowerTrend.record(
            list, kwh: 48.5, at: millis("2026-12-02 08:00"), deviceCode: "DEV-1", calendar: calendar
        )
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result.map(\.at), result.map(\.at).sorted())
        XCTAssertTrue(result.contains { $0.deviceCode == "DEV-2" })
    }

    func testRecordDropsPointsOlderThanRetentionWindow() {
        let old = point("2026-01-01 08:00", 80)
        let recent = point("2026-12-01 08:00", 50)
        let result = PowerTrend.record(
            [old, recent], kwh: 49, at: millis("2026-12-02 08:00"), deviceCode: "DEV-1", calendar: calendar
        )
        XCTAssertFalse(result.contains { $0.at == old.at })
        XCTAssertEqual(result.count, 2)
    }

    // MARK: - 每日用电

    func testDailyWithoutEnoughPointsIsEmpty() {
        XCTAssertTrue(PowerTrend.daily([], deviceCode: "DEV-1", calendar: calendar).isEmpty)
        XCTAssertTrue(
            PowerTrend.daily([point("2026-12-01 08:00", 50)], deviceCode: "DEV-1", calendar: calendar).isEmpty
        )
    }

    func testDailySplitsSameDayDeltaToOneDay() {
        let points = [
            point("2026-12-01 08:00", 50),
            point("2026-12-01 20:00", 48),
        ]
        let daily = PowerTrend.daily(points, deviceCode: "DEV-1", calendar: calendar)
        XCTAssertEqual(daily.count, 1)
        XCTAssertEqual(daily[0].kwh, 2, accuracy: 0.0001)
        XCTAssertEqual(daily[0].samples, 1)
    }

    func testDailyDistributesDeltaAcrossSpanDays() {
        // 12-01 50 度 → 12-04 41 度，跨 3 天，用了 9 度 → 每天 3 度
        let points = [
            point("2026-12-01 08:00", 50),
            point("2026-12-04 08:00", 41),
        ]
        let daily = PowerTrend.daily(points, deviceCode: "DEV-1", calendar: calendar)
        XCTAssertEqual(daily.count, 3)
        for item in daily {
            XCTAssertEqual(item.kwh, 3, accuracy: 0.0001)
        }
    }

    func testDailyIgnoresRechargeJump() {
        // 余额从 10 跳到 60 = 充值，不能算成负用电
        let points = [
            point("2026-12-01 08:00", 10),
            point("2026-12-02 08:00", 60),
            point("2026-12-03 08:00", 58),
        ]
        let daily = PowerTrend.daily(points, deviceCode: "DEV-1", calendar: calendar)
        XCTAssertEqual(daily.count, 1)
        XCTAssertEqual(daily[0].kwh, 2, accuracy: 0.0001)
    }

    func testDailyFiltersByDevice() {
        let points = [
            point("2026-12-01 08:00", 50, device: "DEV-1"),
            point("2026-12-02 08:00", 45, device: "DEV-1"),
            point("2026-12-01 08:00", 900, device: "DEV-2"),
            point("2026-12-02 08:00", 800, device: "DEV-2"),
        ]
        let daily = PowerTrend.daily(points, deviceCode: "DEV-1", calendar: calendar)
        XCTAssertEqual(daily.count, 1)
        XCTAssertEqual(daily[0].kwh, 5, accuracy: 0.0001)
    }

    // MARK: - 汇总

    func testAverageDailyUsesLastSevenEntries() {
        let daily = (0..<10).map { index in
            DailyUsage(dayStart: Int64(index) * 86_400_000, kwh: Double(index + 1), samples: 1)
        }
        // 最后 7 条是 4…10，平均 7
        XCTAssertEqual(PowerTrend.averageDaily(daily) ?? 0, 7, accuracy: 0.0001)
    }

    func testAverageDailyIsNilWhenNothingUsed() {
        XCTAssertNil(PowerTrend.averageDaily([]))
        let zero = [DailyUsage(dayStart: 0, kwh: 0, samples: 1)]
        XCTAssertNil(PowerTrend.averageDaily(zero))
    }

    func testTotalSumsAllDays() {
        let daily = [
            DailyUsage(dayStart: 0, kwh: 1.5, samples: 1),
            DailyUsage(dayStart: 86_400_000, kwh: 2.5, samples: 1),
        ]
        XCTAssertEqual(PowerTrend.total(daily), 4, accuracy: 0.0001)
    }

    func testDaysLeftNeedsARealAverage() {
        XCTAssertNil(PowerTrend.daysLeft(battery: 41.2, average: nil))
        XCTAssertNil(PowerTrend.daysLeft(battery: 41.2, average: 0))
        XCTAssertEqual(PowerTrend.daysLeft(battery: 41.2, average: 2) ?? 0, 20.6, accuracy: 0.0001)
    }

    func testRechargeDaysFlagsOnlyJumpsUp() {
        let points = [
            point("2026-12-01 08:00", 10),
            point("2026-12-02 08:00", 60),
            point("2026-12-03 08:00", 58),
        ]
        let days = PowerTrend.rechargeDays(points, deviceCode: "DEV-1", calendar: calendar)
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0], millis("2026-12-02 00:00"))
    }

    func testFormattingIsStable() {
        XCTAssertEqual(PowerTrend.kwhText(3), "3.00")
        XCTAssertEqual(PowerTrend.kwhText(2.345), "2.35")
        XCTAssertEqual(PowerTrend.daysText(20.55), "21")
        XCTAssertEqual(PowerTrend.daysText(1.24), "1.2")
    }
}
