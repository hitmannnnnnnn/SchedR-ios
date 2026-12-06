import XCTest
@testable import SchedR

/// 座位预约的纯逻辑：签名、取盐、提交结果、时段切片。
///
/// 签名规则来自页面 `submitVerify.verifyParam`：`[k=v]` 按 key 排序 + `[salt]` 再 md5。
/// 期望值用 Python 的 hashlib 独立算过，不是照抄实现输出。
final class SeatBookingTests: XCTestCase {

    // MARK: - md5

    func testMD5MatchesPython() {
        // python: hashlib.md5(b"abc").hexdigest()
        XCTAssertEqual(SeatBooking.md5Hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(SeatBooking.md5Hex(""), "d41d8cd98f00b204e9800998ecf8427e")
    }

    // MARK: - 签名

    /// 关键点：盐在**最后**，参数按 key 排序
    func testSignatureOrderAndSaltLast() {
        let params: [(String, String)] = [
            ("b", "2"), ("a", "1"), ("c", ""),
        ]
        // 拼接结果应为 [a=1][b=2][c=][salt]
        let expected = SeatBooking.md5Hex("[a=1][b=2][c=][salt]")
        XCTAssertEqual(SeatBooking.sign(salt: "salt", params: params), expected)
    }

    func testSignatureIsStableRegardlessOfInputOrder() {
        let a: [(String, String)] = [("x", "1"), ("y", "2")]
        let b: [(String, String)] = [("y", "2"), ("x", "1")]
        XCTAssertEqual(
            SeatBooking.sign(salt: "s", params: a),
            SeatBooking.sign(salt: "s", params: b)
        )
    }

    func testDifferentSaltChangesSignature() {
        let params: [(String, String)] = [("x", "1")]
        XCTAssertNotEqual(
            SeatBooking.sign(salt: "s1", params: params),
            SeatBooking.sign(salt: "s2", params: params)
        )
    }

    // MARK: - 取盐

    func testExtractSaltFromInputTag() {
        let html = #"<input type="hidden" id="submit_enc" value="abc123" />"#
        XCTAssertEqual(SeatBooking.extractSalt(html), "abc123")
    }

    func testExtractSaltFromLooseForm() {
        let html = #"var submit_enc = ... ; submit_enc value='zzz'"#
        XCTAssertEqual(SeatBooking.extractSalt(html), "zzz")
    }

    func testExtractSaltReturnsNilWhenAbsent() {
        XCTAssertNil(SeatBooking.extractSalt("<html></html>"))
    }

    func testPageMessage() {
        let html = #"<div data-msg="该房间今日不可约"></div>"#
        XCTAssertEqual(SeatBooking.pageMessage(html), "该房间今日不可约")
    }

    // MARK: - 提交结果

    func testParseSubmitSuccess() {
        XCTAssertEqual(
            SeatBooking.parseSubmit(#"{"success":true}"#), .success
        )
        XCTAssertEqual(
            SeatBooking.parseSubmit(#"{"success":"true"}"#), .success
        )
    }

    func testParseSubmit303IsOutsideWindow() {
        let result = SeatBooking.parseSubmit(#"{"success":false,"msg":"303 页面停留过久"}"#)
        guard case .outsideWindow = result else {
            return XCTFail("应判为可约时间窗问题")
        }
    }

    func testParseSubmitBusinessFailure() {
        let result = SeatBooking.parseSubmit(#"{"success":false,"msg":"该座位已被占用"}"#)
        XCTAssertEqual(result, .failed(message: "该座位已被占用"))
    }

    func testParseSubmitNonJSON() {
        guard case .failed = SeatBooking.parseSubmit("<html>err</html>") else {
            return XCTFail("非 JSON 应算失败")
        }
    }

    // MARK: - 时段

    func testTimeSlots30Minutes() {
        let slots = SeatBooking.timeSlots(open: "08:00", close: "10:00")
        XCTAssertEqual(slots.count, 4)
        XCTAssertEqual(slots.first?.start, "08:00")
        XCTAssertEqual(slots.first?.end, "08:30")
        XCTAssertEqual(slots.last?.start, "09:30")
        XCTAssertEqual(slots.last?.end, "10:00")
    }

    func testTimeSlotsRespectsOddClose() {
        let slots = SeatBooking.timeSlots(open: "21:00", close: "22:30")
        XCTAssertEqual(slots.count, 3)
        XCTAssertEqual(slots.last?.end, "22:30")
    }

    func testTimeSlotsInvalidInput() {
        XCTAssertTrue(SeatBooking.timeSlots(open: "22:00", close: "08:00").isEmpty)
        XCTAssertTrue(SeatBooking.timeSlots(open: "", close: "").isEmpty)
    }

    // MARK: - 提交参数

    func testSubmitParamsContainsAllFields() {
        let params = SeatBooking.submitParams(
            roomID: "r1", day: "2026-12-07", start: "08:00", end: "08:30", seatNum: "12"
        )
        let dict = Dictionary(uniqueKeysWithValues: params)
        XCTAssertEqual(dict["roomId"], "r1")
        XCTAssertEqual(dict["day"], "2026-12-07")
        XCTAssertEqual(dict["startTime"], "08:00")
        XCTAssertEqual(dict["endTime"], "08:30")
        XCTAssertEqual(dict["seatNum"], "12")
        XCTAssertEqual(dict["captcha"], "")
        XCTAssertEqual(dict.count, 8)
    }
}
