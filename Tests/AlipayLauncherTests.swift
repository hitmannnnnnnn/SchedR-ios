import XCTest
@testable import SchedR

/// 拉起支付宝：URL 组装与支付结果判定。
///
/// 不集成支付宝 SDK，靠 `alipays://platformapi/startapp` 唤起收银台；
/// 结果不依赖回跳 scheme，用服务端 `lastPayStatus` 轮询确认。
final class AlipayLauncherTests: XCTestCase {

    func testBuildsPayURLFromOrderInfo() throws {
        let url = try XCTUnwrap(AlipayLauncher.payURL(orderInfo: "app_id=1&biz_content=x"))
        let text = url.absoluteString
        XCTAssertTrue(text.hasPrefix("alipays://platformapi/startapp?"))
        XCTAssertTrue(text.contains("appId=20000067"))
        XCTAssertTrue(text.contains("url=app_id%3D1%26biz_content%3Dx"),
                      "orderInfo 必须整体百分号编码，否则 & 会被截断")
    }

    func testEmptyOrderInfoYieldsNil() {
        XCTAssertNil(AlipayLauncher.payURL(orderInfo: ""))
        XCTAssertNil(AlipayLauncher.payURL(orderInfo: "   "))
    }

    /// 服务端直接给 alipays:// 链接时优先用它
    func testPrefersDirectURL() throws {
        let url = try XCTUnwrap(
            AlipayLauncher.resolve(orderInfo: "info", url: "alipays://pay/abc")
        )
        XCTAssertEqual(url.absoluteString, "alipays://pay/abc")
    }

    func testFallsBackToOrderInfo() throws {
        let url = try XCTUnwrap(AlipayLauncher.resolve(orderInfo: "info=1", url: ""))
        XCTAssertTrue(url.absoluteString.contains("appId=20000067"))
    }

    func testIgnoresNonAlipayDirectURL() {
        XCTAssertNil(AlipayLauncher.directURL("https://example.com"))
        XCTAssertNil(AlipayLauncher.directURL(""))
    }

    // MARK: - 支付结果

    func testPaidWhenStatusIsThree() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: ["status": "3"])
        XCTAssertTrue(AlipayLauncher.isPaid(result))
    }

    func testNotPaidForOtherStatuses() {
        for status in ["0", "1", "2", "4"] {
            let result = UJingAPI.UJingResult(code: 0, message: "", data: ["status": status])
            XCTAssertFalse(AlipayLauncher.isPaid(result), status)
        }
    }

    func testNotPaidOnFailureResult() {
        XCTAssertFalse(AlipayLauncher.isPaid(UJingAPI.UJingResult(code: 500, message: "", data: ["status": "3"])))
        XCTAssertFalse(AlipayLauncher.isPaid(UJingAPI.UJingResult(code: 0, message: "", data: nil)))
    }
}
