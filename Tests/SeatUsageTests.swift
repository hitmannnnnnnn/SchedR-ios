import XCTest
@testable import SchedR

final class SeatUsageTests: XCTestCase {
    // 真实 2026-12-09 文学借阅区 room/info，仅保留配置、座位号和时间；无个人信息。
    private func fixture() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "seat_literature_day_redacted", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func plan() throws -> SeatDayPlan {
        try SeatDayPlan.parse(fixture(), roomID: "4276", day: "2026-12-09")
    }

    func testRealResponsePreservesThreeDigitNumbers() throws {
        let plan = try plan()
        XCTAssertEqual(plan.numbers.count, 306)
        XCTAssertEqual(plan.numbers.first, "001")
        XCTAssertEqual(plan.numbers.last, "306")
        XCTAssertEqual(plan.reserves.count, 303)
        XCTAssertEqual(plan.slots.count, 30)
    }

    func testRealAllDaySelectionDisablesEverySeatIncluding1To99() throws {
        let plan = try plan()
        let occupied = try plan.occupied(start: "07:00", end: "22:00")
        XCTAssertEqual(occupied.count, 306) // 303 个有预约，另外 3 个配置为停用。
        for number in 1...99 { XCTAssertTrue(occupied.contains(String(number))) }
        XCTAssertEqual(plan.disabled, ["178", "180", "186"])
    }

    func testRealIntervalsUseHalfOpenOverlap() throws {
        let plan = try plan()
        XCTAssertTrue(try plan.occupied(start: "12:00", end: "17:00").contains("1"))
        XCTAssertFalse(try plan.occupied(start: "17:00", end: "18:00").contains("1"))
        XCTAssertTrue(try plan.occupied(start: "18:00", end: "18:30").contains("1"))
    }

    func testInvalidRangesAreRejected() throws {
        let plan = try plan()
        for range in [("10:00", "09:00"), ("09:00", "09:00"), ("06:00", "07:00"), ("07:01", "08:00")] {
            XCTAssertThrowsError(try plan.occupied(start: range.0, end: range.1))
        }
    }

    func testUnknownAndLoginResponsesFailClosed() throws {
        // 合成：失败与缺失字段不许解释成零占用。
        for text in ["{}", "<html>登录</html>", "{\"success\":true,\"data\":{}}", "{\"success\":false,\"msg\":\"服务异常500\"}"] {
            XCTAssertThrowsError(try SeatDayPlan.parse(Data(text.utf8), roomID: "4276", day: "2026-12-09"))
        }
        XCTAssertThrowsError(try SeatDayPlan.parse(Data(#"{"success":false,"msg":"您当前未登录"}"#.utf8), roomID: "4276", day: "2026-12-09")) {
            XCTAssertEqual($0 as? SeatAPI.SeatError, .notLoggedIn)
        }
    }

    func testMissingAndMalformedOccupancyCannotBecomeAvailable() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture()) as? [String: Any])
        for field in ["groupedReservesMap", "seatAttributes", "seatConfig", "serverNow"] {
            var copy = root
            var data = try XCTUnwrap(copy["data"] as? [String: Any])
            data.removeValue(forKey: field)
            copy["data"] = data
            XCTAssertThrowsError(try SeatDayPlan.parse(JSONSerialization.data(withJSONObject: copy), roomID: "4276", day: "2026-12-09"))
        }
        // 合成：预约时间字段损坏必须整体失败。
        var copy = root
        var data = try XCTUnwrap(copy["data"] as? [String: Any])
        data["groupedReservesMap"] = ["001": [["startTime": "坏数据", "endTime": 123]]]
        copy["data"] = data
        XCTAssertThrowsError(try SeatDayPlan.parse(JSONSerialization.data(withJSONObject: copy), roomID: "4276", day: "2026-12-09"))
    }

    func testNumberNormalizationAndDateValidation() {
        XCTAssertEqual(SeatDayPlan.key("001"), SeatDayPlan.key("1"))
        XCTAssertNil(SeatDayPlan.key("0"))
        XCTAssertNil(SeatDayPlan.key("1A"))
        XCTAssertNil(SeatDayPlan.timestamp(day: "2026-02-31", time: "09:00"))
        XCTAssertNil(SeatDayPlan.timestamp(day: "2026-12-09", time: "24:60"))
    }

    func testRoomIdentityMismatchFails() throws {
        XCTAssertThrowsError(try SeatDayPlan.parse(fixture(), roomID: "9999", day: "2026-12-09"))
    }

    func testPastDatesCannotOfferSlots() throws {
        let plan = try plan()
        let afterClosing = try XCTUnwrap(SeatDayPlan.timestamp(day: "2026-12-10", time: "00:00"))
        XCTAssertTrue(plan.availableSlots(now: Date(timeIntervalSince1970: afterClosing / 1000)).isEmpty)
    }
}
