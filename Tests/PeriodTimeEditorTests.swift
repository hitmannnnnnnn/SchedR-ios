import XCTest
@testable import SchedR

/// 作息时间编辑器：时间格式、重排节次、追加、删除、跨零点环绕。
final class PeriodTimeEditorTests: XCTestCase {

    // MARK: - 时间格式（对应上游正则 ^([01]?\d|2[0-3]):([0-5]\d)$）

    func testParseAcceptsValidTimes() {
        XCTAssertEqual(PeriodTimeEditor.parse("08:00")?.hour, 8)
        XCTAssertEqual(PeriodTimeEditor.parse("08:00")?.minute, 0)
        XCTAssertEqual(PeriodTimeEditor.parse("8:00")?.hour, 8, "小时允许 1 位")
        XCTAssertEqual(PeriodTimeEditor.parse("00:00")?.hour, 0)
        XCTAssertEqual(PeriodTimeEditor.parse("23:59")?.hour, 23)
        XCTAssertEqual(PeriodTimeEditor.parse(" 08:00 ")?.hour, 8, "应忽略首尾空白")
    }

    func testParseRejectsInvalidTimes() {
        XCTAssertNil(PeriodTimeEditor.parse("24:00"), "小时到 0-23")
        XCTAssertNil(PeriodTimeEditor.parse("08:60"), "分钟到 00-59")
        XCTAssertNil(PeriodTimeEditor.parse("8:5"), "分钟必须两位")
        XCTAssertNil(PeriodTimeEditor.parse("0800"))
        XCTAssertNil(PeriodTimeEditor.parse(""))
        XCTAssertNil(PeriodTimeEditor.parse("08:00:00"))
        XCTAssertNil(PeriodTimeEditor.parse("ab:cd"))
        XCTAssertNil(PeriodTimeEditor.parse("-1:00"))
    }

    func testFormat() {
        XCTAssertEqual(PeriodTimeEditor.format(hour: 8, minute: 0), "08:00")
        XCTAssertEqual(PeriodTimeEditor.format(hour: 23, minute: 5), "23:05")
    }

    // MARK: - 生成

    func testBuildRenumbersPeriodsByRowOrder() throws {
        let entries = [
            PeriodTimeEditor.Entry(start: "08:00", end: "08:40"),
            PeriodTimeEditor.Entry(start: "08:45", end: "09:25"),
        ]
        let periods = try PeriodTimeEditor.build(entries)

        XCTAssertEqual(periods.count, 2)
        XCTAssertEqual(periods[0].period, 1)
        XCTAssertEqual(periods[0].startText, "08:00")
        XCTAssertEqual(periods[1].period, 2)
        XCTAssertEqual(periods[1].endText, "09:25")
    }

    func testBuildThrowsWithRowNumber() {
        let entries = [
            PeriodTimeEditor.Entry(start: "08:00", end: "08:40"),
            PeriodTimeEditor.Entry(start: "bad", end: "09:25"),
        ]
        XCTAssertThrowsError(try PeriodTimeEditor.build(entries)) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("第 2 节"), "错误要指出是第几行：\(message)")
        }
    }

    // MARK: - 追加 / 删除

    func testAppendedFollowsLastPeriod() {
        let entries = [PeriodTimeEditor.Entry(start: "08:00", end: "08:40")]
        let next = PeriodTimeEditor.appended(after: entries)
        XCTAssertEqual(next.start, "08:45", "结束 + 5 分钟")
        XCTAssertEqual(next.end, "09:25", "时长 40 分钟")
    }

    func testAppendedDefaultsWhenEmpty() {
        let next = PeriodTimeEditor.appended(after: [])
        XCTAssertEqual(next.start, "08:45", "空表按默认 08:40 兜底再 +5")
        XCTAssertEqual(next.end, "09:25")
    }

    func testAppendedWrapsAroundMidnight() {
        let entries = [PeriodTimeEditor.Entry(start: "23:00", end: "23:50")]
        let next = PeriodTimeEditor.appended(after: entries)
        XCTAssertEqual(next.start, "23:55")
        XCTAssertEqual(next.end, "00:35", "跨零点要环绕到次日")
    }

    func testRemovingKeepsAtLeastOne() {
        let two = [
            PeriodTimeEditor.Entry(start: "08:00", end: "08:40"),
            PeriodTimeEditor.Entry(start: "08:45", end: "09:25"),
        ]
        XCTAssertEqual(PeriodTimeEditor.removing(two, at: 0).count, 1)
        XCTAssertEqual(PeriodTimeEditor.removing(two, at: 0).first?.start, "08:45")

        let one = [PeriodTimeEditor.Entry(start: "08:00", end: "08:40")]
        XCTAssertEqual(PeriodTimeEditor.removing(one, at: 0).count, 1, "只剩一节时不能删")
    }

    func testRemovingOutOfRangeIsNoop() {
        let entries = [PeriodTimeEditor.Entry(start: "08:00", end: "08:40")]
        XCTAssertEqual(PeriodTimeEditor.removing(entries, at: 5), entries)
    }

    // MARK: - 往返

    func testEntriesRoundTrip() throws {
        let original = defaultPeriodTimes()
        let entries = PeriodTimeEditor.entries(from: original)
        let rebuilt = try PeriodTimeEditor.build(entries)

        XCTAssertEqual(rebuilt.count, original.count)
        XCTAssertEqual(rebuilt, original, "默认作息表应能无损往返")
        XCTAssertTrue(PeriodTimeEditor.isUnchanged(entries, comparedTo: original))
    }

    func testEntriesSortedByPeriod() {
        let shuffled = [
            PeriodTime(period: 2, startHour: 8, startMinute: 45, endHour: 9, endMinute: 25),
            PeriodTime(period: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 40),
        ]
        let entries = PeriodTimeEditor.entries(from: shuffled)
        XCTAssertEqual(entries.first?.start, "08:00", "应按节次排序")
    }
}
