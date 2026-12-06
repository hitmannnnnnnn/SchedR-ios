import XCTest
@testable import SchedR

/// 微信 App 支付参数的解析与链接拼装。
///
/// 注意：能否真的拉起微信取决于 appid 与调用方绑定，这里只测「拼得对不对」。
final class WeChatLauncherTests: XCTestCase {

    private func result(_ data: Any?) -> UJingAPI.UJingResult {
        UJingAPI.UJingResult(code: 0, message: "", data: data)
    }

    private let full: [String: Any] = [
        "appid": "wx1234567890",
        "partnerid": "1900000109",
        "prepayid": "wx20261207000000",
        "noncestr": "abc123",
        "timestamp": "1796563200",
        "package": "Sign=WXPay",
        "sign": "SIG",
    ]

    func testParsesParamsFromPayInfo() {
        let params = WeChatLauncher.params(result(["payInfo": full]))
        XCTAssertEqual(params?.appID, "wx1234567890")
        XCTAssertEqual(params?.prepayID, "wx20261207000000")
        XCTAssertTrue(params?.complete == true)
    }

    /// payInfo 为 JSON 字符串（部分渠道如此）
    func testParsesParamsFromJSONString() throws {
        let json = try JSONSerialization.data(withJSONObject: full, options: [])
        let text = String(data: json, encoding: .utf8)!
        let params = WeChatLauncher.params(result(["payInfo": text]))
        XCTAssertEqual(params?.partnerID, "1900000109")
    }

    /// 缺字段时不返回（避免拼出一个必然失败的链接）
    func testIncompleteParamsReturnNil() {
        var partial = full
        partial.removeValue(forKey: "prepayid")
        XCTAssertNil(WeChatLauncher.params(result(["payInfo": partial])))
    }

    func testPayURLShape() throws {
        let params = try XCTUnwrap(WeChatLauncher.params(result(["payInfo": full])))
        let url = try XCTUnwrap(WeChatLauncher.payURL(params))
        let text = url.absoluteString
        XCTAssertTrue(text.hasPrefix("weixin://app/wx1234567890/pay/?"))
        XCTAssertTrue(text.contains("partnerid=1900000109"))
        XCTAssertTrue(text.contains("prepayid=wx20261207000000"))
        XCTAssertTrue(text.contains("sign=SIG"))
    }

    /// 没有 package 时用默认 Sign=WXPay
    func testDefaultPackage() throws {
        var partial = full
        partial.removeValue(forKey: "package")
        let params = try XCTUnwrap(WeChatLauncher.params(result(["payInfo": partial])))
        let url = try XCTUnwrap(WeChatLauncher.payURL(params))
        XCTAssertTrue(url.absoluteString.contains("package=Sign%3DWXPay")
                      || url.absoluteString.contains("package=Sign=WXPay"))
    }
}
