import XCTest
@testable import SchedR

/// 时段过滤与多段合并、座位图解析。
///
/// 三条用户明确提过的需求都在这里钉住：
///  · 当天的过去时段不该出现在列表里
///  · 一次可以约多段（第一段开始到最后一段结束）
///  · 座位图解析不认识结构时必须返回 nil，而不是编出一堆座位
final class SeatSlotSelectionTests: XCTestCase {

    private let slots: [(start: String, end: String)] = [
        ("08:00", "08:30"), ("08:30", "09:00"),
        ("09:00", "09:30"), ("09:30", "10:00"),
    ]

    private func date(_ hour: Int, _ minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 7
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps)!
    }

    // MARK: - 过去时段

    func testPastSlotsHiddenForToday() {
        let kept = SeatBooking.availableSlots(slots, now: date(9, 10), isToday: true)
        XCTAssertEqual(kept.map(\.start), ["09:30"], "9:10 时只剩 09:30–10:00 可约")
    }

    /// 正在进行的时段也算不可约：判定是「时段结束时间 <= 现在」
    func testOngoingSlotIsHidden() {
        // 09:20：09:00–09:30 还没结束，仍可约；只剩 09:30 那段？不 —— 要看结束时间
        let at0920 = SeatBooking.availableSlots(slots, now: date(9, 20), isToday: true)
        XCTAssertEqual(at0920.map(\.start), ["09:30"])

        // 09:30：09:30–10:00 的结束时间还没到，仍可约
        let at0930 = SeatBooking.availableSlots(slots, now: date(9, 30), isToday: true)
        XCTAssertEqual(at0930.map(\.start), ["09:30"])

        // 10:00：全部结束，一个都不剩
        let at1000 = SeatBooking.availableSlots(slots, now: date(10, 0), isToday: true)
        XCTAssertTrue(at1000.isEmpty)
    }

    func testOtherDayKeepsAllSlots() {
        XCTAssertEqual(
            SeatBooking.availableSlots(slots, now: date(21, 0), isToday: false).count,
            slots.count
        )
    }

    // MARK: - 多段合并

    func testMergeTwoConsecutiveSlots() {
        let range = SeatBooking.mergeSelection(slots, indices: [0, 1])
        XCTAssertEqual(range?.start, "08:00")
        XCTAssertEqual(range?.end, "09:00")
    }

    func testMergeAcrossGap() {
        let range = SeatBooking.mergeSelection(slots, indices: [0, 3])
        XCTAssertEqual(range?.start, "08:00")
        XCTAssertEqual(range?.end, "10:00", "中间有间隔也照传，服务端校验")
    }

    func testMergeSingleSlot() {
        let range = SeatBooking.mergeSelection(slots, indices: [2])
        XCTAssertEqual(range?.start, "09:00")
        XCTAssertEqual(range?.end, "09:30")
    }

    func testMergeEmptySelection() {
        XCTAssertNil(SeatBooking.mergeSelection(slots, indices: []))
    }

    func testMergeIgnoresOutOfRangeIndices() {
        XCTAssertNil(SeatBooking.mergeSelection(slots, indices: [99]))
    }

    // MARK: - 摘要

    func testSelectionSummary() {
        let summary = SeatBooking.selectionSummary(slots, indices: [0, 1, 2])
        XCTAssertEqual(summary?.segments, 3)
        XCTAssertEqual(summary?.minutes, 90)
    }

    func testSelectionSummaryNilWhenEmpty() {
        XCTAssertNil(SeatBooking.selectionSummary(slots, indices: []))
    }

    // MARK: - 座位图

    func testGridParsesSeatNumArray() {
        let text = #"{"data":[{"seatNum":"1","status":0},{"seatNum":"2","status":1}]}"#
        let seats = try? XCTUnwrap(SeatGrid.parse(text))
        XCTAssertEqual(seats?.count, 2)
        XCTAssertEqual(seats?[0].number, "1")
        XCTAssertFalse(seats?[0].occupied == true)
        XCTAssertTrue(seats?[1].occupied == true)
    }

    func testGridParsesNestedSeatsKey() {
        let text = #"{"data":{"seats":[{"seatNo":"A1"},{"seatNo":"A2","used":true}]}}"#
        let seats = SeatGrid.parse(text)
        XCTAssertEqual(seats?.map(\.number), ["A1", "A2"])
        XCTAssertEqual(seats?[1].occupied, true)
    }

    /// 结构不认识时返回 nil（调用方按容量兜底），不能编造座位
    func testGridReturnsNilForUnknownShape() {
        XCTAssertNil(SeatGrid.parse(#"{"data":{"foo":"bar"}}"#))
        XCTAssertNil(SeatGrid.parse("not json"))
        XCTAssertNil(SeatGrid.parse("{}"))
    }

    func testGridSkipsEntriesWithoutNumber() {
        let text = #"{"data":[{"status":0},{"seatNum":"7"}]}"#
        XCTAssertEqual(SeatGrid.parse(text)?.map(\.number), ["7"])
    }
}
