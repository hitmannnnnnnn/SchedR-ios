import XCTest
@testable import SchedR

/// 座位「空闲数」的解析：两种返回形态都要能抠出座位号。
///
/// 区域列表接口本身不给空位数（上游也是 `available = -1`），
/// 空位要靠 `getusedseatnums` 按房间+时段查 —— 解析错了就会显示成
/// 「每天空位数都一样」或者干脆 0。
final class SeatUsageTests: XCTestCase {

    func testParsesSeatNumField() {
        let text = #"{"code":1,"data":[{"seatNum":211},{"seatNum":"212"}]}"#
        XCTAssertEqual(SeatAPI.parseUsedSeatNumbers(text), ["211", "212"])
    }

    func testParsesPlainArrayFallback() {
        XCTAssertEqual(SeatAPI.parseUsedSeatNumbers(#"["211","212","305"]"#), ["211", "212", "305"])
    }

    func testParsesEmptyResponseAsNoUsage() {
        XCTAssertTrue(SeatAPI.parseUsedSeatNumbers("{}").isEmpty)
    }

    func testDeduplicatesRepeatedSeatNumbers() {
        let text = #"[{"seatNum":7},{"seatNum":7},{"seatNum":8}]"#
        XCTAssertEqual(SeatAPI.parseUsedSeatNumbers(text), ["7", "8"])
    }

    /// 与列表接口的 capacity 相减得到空闲数；不能出现负数
    func testFreeSeatsNeverNegative() {
        let used = SeatAPI.parseUsedSeatNumbers(#"["1","2","3"]"#)
        let capacity = 2
        XCTAssertEqual(max(capacity - used.count, 0), 0)
    }
}
