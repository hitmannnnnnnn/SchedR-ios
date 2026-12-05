import XCTest
@testable import SchedR

/// 座位预约的房间列表。
///
/// 数据来源说明（严格遵守「不编造」）：
///  · `seat_not_logged_in.json` —— **真实抓包**，2026-12-05 请求
///    `reserve.chaoxing.com/data/apps/seatengine/room/list` 得到；
///  · 下面的成功态 JSON 是**合成的**，字段名取自上游 `SeatRepository.kt` 的解析代码，
///    具体值由我构造。**成功态的真实响应需要学习通登录态才能抓到**，
///    在拿到真机样本前，这个测试只保证「按已知字段名能解析」，不保证线上仍然如此。
final class SeatAPITests: XCTestCase {

    private let calendar = Calendar.current

    private func fixtureData(_ name: String) throws -> Data {
        let bundle = Bundle(for: SeatAPITests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: name, withExtension: "json"),
            "测试资源缺失：\(name).json"
        )
        return try Data(contentsOf: url)
    }

    // MARK: - 真实响应

    func testNotLoggedInResponseIsDetected() throws {
        let data = try fixtureData("seat_not_logged_in")
        XCTAssertThrowsError(try SeatAPI.parseRooms(data, day: "2026-12-05")) { error in
            XCTAssertEqual(error as? SeatAPI.SeatError, .notLoggedIn,
                           "真实响应 {\"msg\":\"您当前未登录\",\"success\":false} 应识别为未登录")
        }
    }

    // MARK: - 工作日键

    func testWeekdayKey() {
        // 已用 Python 核对：2026-09-07 是周一，2026-09-10 周四，2026-12-05 周六
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-09-07", calendar: calendar), "mon")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-09-08", calendar: calendar), "tues")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-09-09", calendar: calendar), "wed")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-09-10", calendar: calendar), "thur",
                       "周四是 thur，不是 thu —— 上游用词")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-09-11", calendar: calendar), "fri")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-12-05", calendar: calendar), "sat")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-09-13", calendar: calendar), "sun")
    }

    func testWeekdayKeyFallsBackToMondayOnBadInput() {
        XCTAssertEqual(SeatAPI.weekdayKey(for: "bad", calendar: calendar), "mon")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-13-05", calendar: calendar), "mon", "13 月非法")
        XCTAssertEqual(SeatAPI.weekdayKey(for: "2026-02-31", calendar: calendar), "mon", "2 月没有 31 日")
    }

    // MARK: - URL

    func testRoomsURLContainsExpectedParameters() throws {
        let url = try XCTUnwrap(SeatAPI.roomsURL(day: "2026-12-05"))
        let text = url.absoluteString
        XCTAssertTrue(text.hasPrefix("https://reserve.chaoxing.com/data/apps/seatengine/room/list?"))
        XCTAssertTrue(text.contains("day=2026-12-05"))
        XCTAssertTrue(text.contains("deptIdEnc=28268795befd8205"))
        XCTAssertTrue(text.contains("seatId=1416"))
        XCTAssertTrue(text.contains("pageSize=100"))
    }

    // MARK: - 合成成功态

    func testParseSyntheticSuccessPayload() throws {
        // ★ 合成数据：字段名来自上游解析代码，值是我构造的
        let json = """
        {"success":true,"data":{"seatRoomList":[
          {"id":9001,
           "firstLevelName":"二楼","secondLevelName":"文学借阅区","thirdLevelName":"",
           "capacity":120,
           "seatEngineSpecialTime":{"satStartTime":"08:00","satEndTime":"22:00",
                                    "monStartTime":"07:30","monEndTime":"21:30"}},
          {"id":9002,"firstLevelName":"三楼","capacity":"80",
           "seatEngineSpecialTime":{"satStartTime":"","satEndTime":""}},
          {"firstLevelName":"没有 id 的房间"}
        ]}}
        """
        let rooms = try SeatAPI.parseRooms(Data(json.utf8), day: "2026-12-05", calendar: calendar)

        XCTAssertEqual(rooms.count, 2, "没有 id 的房间应被丢弃")

        XCTAssertEqual(rooms[0].id, "9001")
        XCTAssertEqual(rooms[0].name, "二楼 · 文学借阅区", "三级分类为空时不参与拼接")
        XCTAssertEqual(rooms[0].capacity, 120)
        XCTAssertEqual(rooms[0].openText, "08:00-22:00", "周六应取 sat 的时段")
        XCTAssertEqual(rooms[0].available, -1, "列表接口不给可用数")

        XCTAssertEqual(rooms[1].capacity, 80, "字符串数字也要能解析")
        XCTAssertEqual(rooms[1].openText, "", "时段为空时不显示")
    }

    func testParseUsesWeekdaySpecificOpenTime() throws {
        // 同一天换成周一，应取 mon 的时段
        let json = """
        {"success":true,"data":{"seatRoomList":[
          {"id":1,"firstLevelName":"二楼","capacity":10,
           "seatEngineSpecialTime":{"satStartTime":"08:00","satEndTime":"22:00",
                                    "monStartTime":"07:30","monEndTime":"21:30"}}
        ]}}
        """
        let rooms = try SeatAPI.parseRooms(
            Data(json.utf8), day: "2026-09-07", calendar: calendar
        )
        XCTAssertEqual(rooms.first?.openText, "07:30-21:30")
    }

    func testParseEmptyList() throws {
        let rooms = try SeatAPI.parseRooms(
            Data(#"{"success":true,"data":{"seatRoomList":[]}}"#.utf8),
            day: "2026-12-05", calendar: calendar
        )
        XCTAssertTrue(rooms.isEmpty)
    }

    func testParseNonJSONThrows() {
        XCTAssertThrowsError(
            try SeatAPI.parseRooms(Data("not json".utf8), day: "2026-12-05")
        )
    }

    // MARK: - 占座判定

    func testSeatBusyOverlapSemantics() {
        var plan = DayPlan.empty
        plan.reserves = [7: [SeatBusyInterval(startMs: 1_000, endMs: 2_000)]]

        XCTAssertTrue(plan.seatBusy(seatNum: 7, startMs: 1_500, endMs: 1_600), "完全落在占用区间内")
        XCTAssertTrue(plan.seatBusy(seatNum: 7, startMs: 500, endMs: 1_500), "前半段相交")
        XCTAssertFalse(plan.seatBusy(seatNum: 7, startMs: 2_000, endMs: 3_000),
                       "半开区间：结束点相等不算相交")
        XCTAssertFalse(plan.seatBusy(seatNum: 7, startMs: 0, endMs: 1_000),
                       "结束点相等不算相交")
        XCTAssertFalse(plan.seatBusy(seatNum: 8, startMs: 1_500, endMs: 1_600), "别的座位不影响")
    }

    func testSlotFullFlag() {
        XCTAssertTrue(SeatSlot(start: "08:00", end: "08:30", freeSeats: 0).full)
        XCTAssertTrue(SeatSlot(start: "08:00", end: "08:30", freeSeats: -1).full)
        XCTAssertFalse(SeatSlot(start: "08:00", end: "08:30", freeSeats: 3).full)
        XCTAssertEqual(SeatSlot(start: "08:00", end: "08:30", freeSeats: 3).label, "08:00-08:30")
    }
}
