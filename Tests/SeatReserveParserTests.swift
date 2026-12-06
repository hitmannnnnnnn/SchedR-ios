import XCTest
@testable import SchedR

/// 我的预约解析：必须能区分「真没有记录」与「解析不了」。
///
/// 之前三种情况都返回空数组，界面统一显示「没有预约记录」——
/// 用户无法判断是登录态过期、字段名不同，还是真的没预约。
final class SeatReserveParserTests: XCTestCase {

    func testParsesReserveList() {
        let text = """
        {"code":1,"data":{"reserveList":[{"id":"r1","seatNum":"200","roomId":"4276",
        "firstLevelName":"三楼","secondLevelName":"社科一借阅区","status":0}]}}
        """
        guard case .parsed(let rows) = SeatReserveParser.parse(text) else {
            return XCTFail("应解析成功")
        }
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].id, "r1")
        XCTAssertEqual(rows[0].seatNum, "200")
        XCTAssertEqual(rows[0].room, "三楼 · 社科一借阅区")
        XCTAssertEqual(rows[0].roomID, "4276")
        XCTAssertEqual(rows[0].status, 0)
    }

    /// 别的版本把字段叫 list / records / rows
    func testParsesAlternativeListKeys() {
        for key in ["list", "records", "rows", "reserves"] {
            let text = #"{"data":{"\#(key)":[{"id":"x","seatNum":"7","status":1}]}}"#
            guard case .parsed(let rows) = SeatReserveParser.parse(text) else {
                return XCTFail("\(key) 应解析成功")
            }
            XCTAssertEqual(rows.count, 1, key)
        }
    }

    /// data 直接是数组
    func testParsesDataAsArray() {
        let text = #"{"data":[{"id":"a","seatNum":"1","status":0}]}"#
        guard case .parsed(let rows) = SeatReserveParser.parse(text) else {
            return XCTFail("data 为数组时应解析成功")
        }
        XCTAssertEqual(rows.first?.id, "a")
    }

    /// 空列表是「真的没有记录」，不是解析失败
    func testEmptyReserveListIsParsed() {
        let text = #"{"data":{"reserveList":[]}}"#
        guard case .parsed(let rows) = SeatReserveParser.parse(text) else {
            return XCTFail("空列表应算解析成功")
        }
        XCTAssertTrue(rows.isEmpty)
    }

    func testMissingListFieldReportsKeys() {
        let text = #"{"data":{"total":0,"page":1}}"#
        guard case .noListField(let keys, _) = SeatReserveParser.parse(text) else {
            return XCTFail("应报字段缺失")
        }
        XCTAssertEqual(keys, ["page", "total"])
    }

    func testHTMLResponseIsNotJSON() {
        guard case .notJSON(let snippet) = SeatReserveParser.parse("<html>登录</html>") else {
            return XCTFail("HTML 应判非 JSON")
        }
        XCTAssertTrue(snippet.contains("html"))
    }

    func testEmptyResponseIsNotJSON() {
        guard case .notJSON = SeatReserveParser.parse("   ") else {
            return XCTFail("空响应应判非 JSON")
        }
    }

    /// 缺 id 的条目要丢掉（签到/退座都靠 id）
    func testEntryWithoutIDIsDropped() {
        let text = #"{"data":{"reserveList":[{"seatNum":"1"},{"id":"ok"}]}}"#
        guard case .parsed(let rows) = SeatReserveParser.parse(text) else {
            return XCTFail("应解析成功")
        }
        XCTAssertEqual(rows.map(\.id), ["ok"])
    }

    /// roomName 作为楼层名的兜底
    func testRoomNameFallback() {
        let text = #"{"data":{"reserveList":[{"id":"r","roomName":"四楼 · 理工二"}]}}"#
        guard case .parsed(let rows) = SeatReserveParser.parse(text),
              let first = rows.first else {
            return XCTFail("应解析成功")
        }
        XCTAssertEqual(first.room, "四楼 · 理工二")
    }
}
