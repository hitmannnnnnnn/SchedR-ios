import XCTest
@testable import SchedR

/// 扫码签到：判断是不是座位码、把参数拼到 URL 上。
///
/// 上游的做法是「扫到码里的 URL → 拼 num/reserveId/room/signType → 用 WebView 打开」，
/// 所以这里最容易出错的是**拼接**：已有查询串时要接 `&`、参数要转义、
/// 非座位码要拒绝（否则会把一张无关二维码当签到提交）。
final class SeatCheckInTests: XCTestCase {

    private let seatCode =
        "https://reserve.chaoxing.com/front/apps/seatengine/code?code=ABC123&roomId=4276"

    func testRecognisesSeatCode() {
        XCTAssertTrue(SeatCheckIn.isSeatCode(seatCode))
        XCTAssertFalse(SeatCheckIn.isSeatCode("https://example.com/other"))
        XCTAssertFalse(SeatCheckIn.isSeatCode(""))
    }

    func testComposeURLAppendsAllParams() throws {
        let url = try XCTUnwrap(SeatCheckIn.composeURL(
            scanned: seatCode, seatNum: "200", reserveID: "r-1", roomID: "4276", signType: 1
        ))
        let text = url.absoluteString
        XCTAssertTrue(text.contains("num=200"))
        XCTAssertTrue(text.contains("reserveId=r-1"))
        XCTAssertTrue(text.contains("room=4276"))
        XCTAssertTrue(text.contains("signType=1"))
        XCTAssertTrue(text.contains("code=ABC123"), "原有参数必须保留")
    }

    /// 码里已有 ? 时要用 & 连接，不能出现两个 ?
    func testComposeURLUsesAmpersandWhenQueryExists() throws {
        let url = try XCTUnwrap(SeatCheckIn.composeURL(
            scanned: seatCode, seatNum: "1", reserveID: "r", roomID: "9", signType: 2
        ))
        XCTAssertEqual(
            url.absoluteString.filter { $0 == "?" }.count, 1,
            "只应有一个问号"
        )
    }

    /// 码里没有查询串时要用 ? 连接
    func testComposeURLAddsQuestionMarkWhenMissing() throws {
        let url = try XCTUnwrap(SeatCheckIn.composeURL(
            scanned: "https://reserve.chaoxing.com/front/apps/seatengine/code",
            seatNum: "1", reserveID: "r", roomID: "9", signType: 1
        ))
        XCTAssertTrue(url.absoluteString.contains("?num=1"))
    }

    func testComposeRejectsNonSeatCode() {
        XCTAssertNil(SeatCheckIn.composeURL(
            scanned: "https://example.com/x", seatNum: "1", reserveID: "r", roomID: "9",
            signType: 1
        ))
    }

    func testTitleBySignType() {
        XCTAssertEqual(SeatCheckIn.title(for: 1), "扫码签到")
        XCTAssertEqual(SeatCheckIn.title(for: 2), "扫回座位")
    }
}
