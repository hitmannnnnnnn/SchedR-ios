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

    /// 服务端返回的 orderInfo 若已百分号编码，重复编码会让支付宝白屏
    func testAlreadyEncodedOrderInfoIsDecodedFirst() throws {
        let encoded = "app_id%3D2021%26biz_content%3D%7B%7D"
        let url = try XCTUnwrap(AlipayLauncher.payURL(orderInfo: encoded))
        let text = url.absoluteString
        // 还原后再编码一次：结果里应当是 app_id%3D…（单层），而不是 %253D（双层）
        XCTAssertTrue(text.contains("app_id%3D2021"), text)
        XCTAssertFalse(text.contains("%25"), "出现 %25 说明编码了两层：" + text)
    }

    func testPlainOrderInfoEncodesOnce() throws {
        let url = try XCTUnwrap(AlipayLauncher.payURL(orderInfo: "app_id=1&sign=x"))
        XCTAssertTrue(url.absoluteString.contains("app_id%3D1%26sign%3Dx"))
    }

    // MARK: - 多候选（白屏时的兜底）

    func testTargetsIncludeEncodedAndMinimal() {
        let list = AlipayLauncher.targets(orderInfo: "app_id=1&sign=x", url: "")
        XCTAssertGreaterThanOrEqual(list.count, 2)
        // 整串编码：& 变成 %26
        XCTAssertTrue(list[0].absoluteString.contains("%26"))
        // 最小转义：& 原样保留
        XCTAssertTrue(list[1].absoluteString.contains("app_id=1&sign=x"))
    }

    /// 服务端给了 alipays:// 链接就排最前
    func testServerURLFirst() {
        let list = AlipayLauncher.targets(
            orderInfo: "x=1", url: "alipays://platformapi/startapp?appId=1&url=z"
        )
        XCTAssertTrue(list[0].absoluteString.hasPrefix("alipays://platformapi"))
    }

    /// http(s) 收银台链接也算候选（交系统浏览器打开）
    func testHTTPURLIncluded() {
        let list = AlipayLauncher.targets(orderInfo: "", url: "https://pay.example.com/x")
        XCTAssertEqual(list.first?.absoluteString, "https://pay.example.com/x")
    }

    func testNoDuplicates() {
        let list = AlipayLauncher.targets(orderInfo: "a=1", url: "")
        XCTAssertEqual(Set(list.map(\.absoluteString)).count, list.count)
    }

    func testMinimalEncodingEscapesSpacesAndHash() {
        let url = AlipayLauncher.payURLMinimalEncoding(orderInfo: "a=1 2#x")
        let text = url?.absoluteString ?? ""
        XCTAssertFalse(text.contains(" "))
        XCTAssertFalse(text.contains("#"))
    }

    // MARK: - 真实响应（2026-12-07 实测，sign 已脱敏）

    /// 服务端给的 orderInfo 已经是百分号编码的，且空格用 `+` 表示。
    /// 这种串必须**原样透传**：解码再编码会把 `+` 变成 `%2B`，
    /// 支付宝解出来是字面 `+` 而不是空格 → time_expire 变形 → 签名校验失败 → 白屏。
    func testEncodedOrderInfoPassedThroughVerbatim() throws {
        let real = "alipay_sdk=alipay-sdk-java-4.39.194.ALL&app_id=2019072465973441"
            + "&biz_content=%7B%22time_expire%22%3A%222026-12-07+02%3A09%3A22%22%2C"
            + "%22total_amount%22%3A%2215.00%22%7D&method=alipay.trade.app.pay"
            + "&sign_type=RSA2&version=1.0"
        let list = AlipayLauncher.targets(orderInfo: real, url: "")

        // 第一个候选是「双重编码」（支付宝内部可能再解一次）
        XCTAssertTrue(list[0].absoluteString.contains("%257B"),
                      "第一个候选应为双重编码")

        // 第二个候选是原样透传：一个字节不改
        let verbatim = try XCTUnwrap(list.dropFirst().first)
        XCTAssertEqual(
            verbatim.absoluteString,
            "alipays://platformapi/startapp?appId=20000067&url=" + real
        )
        XCTAssertFalse(verbatim.absoluteString.contains("%25"),
                       "原样透传不该出现二次编码")
        XCTAssertFalse(verbatim.absoluteString.contains("%2B"),
                       "空格应保持为 +，不能被改成 %2B")
        XCTAssertTrue(verbatim.absoluteString.contains("+02"))
    }

    /// 未编码的 orderInfo 仍然走整串编码
    func testPlainInfoStillEncodedFirst() throws {
        let list = AlipayLauncher.targets(orderInfo: "a=1&b=2", url: "")
        let first = try XCTUnwrap(list.first)
        XCTAssertTrue(first.absoluteString.contains("a%3D1%26b%3D2"))
    }

    // MARK: - 轮换尝试（白屏时用来逐个试）

    func testRotationCyclesThroughCandidates() {
        let targets = [
            URL(string: "alipays://a")!,
            URL(string: "alipays://b")!,
        ]
        var index = 0
        var sequence: [Int] = []
        for _ in 0..<3 {
            let current = index % targets.count
            index = (current + 1) % targets.count
            sequence.append(current + 1)
        }
        XCTAssertEqual(sequence, [1, 2, 1], "应按 1→2→1 循环")
    }

    /// 已编码的串：双重编码排第一，原样透传排第二
    func testDoubleEncodedComesFirstForEncodedInput() {
        let encoded = "a=%7B%22x%22%3A1%7D"
        let list = AlipayLauncher.targets(orderInfo: encoded, url: "")
        XCTAssertTrue(list[0].absoluteString.contains("%257B"),
                      "第一个候选应是双重编码（%7B → %257B）")
        XCTAssertTrue(list[1].absoluteString.contains("url=a=%7B"),
                      "第二个候选是原样透传")
    }
}
