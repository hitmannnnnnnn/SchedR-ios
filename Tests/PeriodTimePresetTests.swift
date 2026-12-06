import XCTest
@testable import SchedR

/// 默认作息表本身（天津工业大学，全校通用）。
///
/// 这些数值来自使用者 2026-12 提供的教务作息表，**不是推测**。
/// 之前默认表照抄上游（08:00 起），真机上导致课表左侧时间与上课提醒
/// 整体提前 20 分钟，所以必须有一条测试把这个表钉住 ——
/// 否则以后谁改默认值都不会被发现。
final class PeriodTimePresetTests: XCTestCase {

    private let expected: [(period: Int, start: String, end: String)] = [
        (1, "08:20", "09:05"),
        (2, "09:15", "10:00"),
        (3, "10:20", "11:05"),
        (4, "11:15", "12:00"),
        (5, "14:00", "14:45"),
        (6, "14:55", "15:40"),
        (7, "16:00", "16:45"),
        (8, "16:55", "17:40"),
        (9, "18:30", "19:15"),
        (10, "19:25", "20:10"),
    ]

    func testPresetMatchesSchoolTable() {
        let times = defaultPeriodTimes()
        XCTAssertEqual(times.count, expected.count, "本校 10 节")

        for (index, row) in expected.enumerated() {
            let time = times[index]
            XCTAssertEqual(time.period, row.period)
            XCTAssertEqual(time.startText, row.start, "第 \(row.period) 节开始时间")
            XCTAssertEqual(time.endText, row.end, "第 \(row.period) 节结束时间")
        }
    }

    /// 节次必须递增、节与节之间不能重叠或倒流
    func testPresetIsMonotonicAndNonOverlapping() {
        let times = defaultPeriodTimes()
        for (previous, current) in zip(times, times.dropFirst()) {
            XCTAssertLessThan(previous.period, current.period, "节次必须递增")
            let previousEnd = previous.endHour * 60 + previous.endMinute
            let currentStart = current.startHour * 60 + current.startMinute
            XCTAssertLessThanOrEqual(
                previousEnd, currentStart,
                "第 \(previous.period) 节结束（\(previous.endText)）不应晚于第 \(current.period) 节开始（\(current.startText)）"
            )
        }
    }

    /// 每节时长都是 45 分钟（本校作息为 45 分钟一节）
    func testEachPeriodLasts45Minutes() {
        for time in defaultPeriodTimes() {
            let start = time.startHour * 60 + time.startMinute
            let end = time.endHour * 60 + time.endMinute
            XCTAssertEqual(end - start, 45, "第 \(time.period) 节时长")
        }
    }

    /// 上午最后一节在 12:00 结束、下午第一节 14:00 开始（午休）
    func testLunchBreakWindow() {
        let times = defaultPeriodTimes()
        XCTAssertEqual(times[3].endText, "12:00")
        XCTAssertEqual(times[4].startText, "14:00")
    }
}
