import XCTest
@testable import TGYou

final class ExpressTests: XCTestCase {
    func testIdentityRefreshBoundaryAndInactiveSuppression() {
        // 合成时钟：验证60秒边界、后台停刷及失败重试间隔，不代表平台有效期。
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let due = start.addingTimeInterval(60)
        XCTAssertTrue(ExpressRefreshPolicy.isFresh(start, now: start.addingTimeInterval(59.9)))
        XCTAssertFalse(ExpressRefreshPolicy.isFresh(start, now: due))
        XCTAssertFalse(ExpressRefreshPolicy.isFresh(start, now: start.addingTimeInterval(-1)))
        XCTAssertFalse(ExpressRefreshPolicy.shouldRefresh(nextAttempt: due, now: start.addingTimeInterval(59), busy: false, active: true))
        XCTAssertTrue(ExpressRefreshPolicy.shouldRefresh(nextAttempt: due, now: due, busy: false, active: true))
        XCTAssertFalse(ExpressRefreshPolicy.shouldRefresh(nextAttempt: due, now: due, busy: true, active: true))
        XCTAssertFalse(ExpressRefreshPolicy.shouldRefresh(nextAttempt: nil, now: due, busy: false, active: false))
        XCTAssertTrue(ExpressRefreshPolicy.shouldRefresh(nextAttempt: nil, now: due, busy: false, active: true))
        XCTAssertTrue(ExpressRefreshPolicy.shouldRefresh(nextAttempt: due, now: start.addingTimeInterval(-10), busy: false, active: true))
    }
    @MainActor
    func testPddWebKitSignatureWithSyntheticTime() async throws {
        // 合成时钟，仅验证真实移植的JS能在iOS WebKit运行，不证明平台放行。
        let generator = PddSignature()
        let signature = try await generator.generate(serverTime: "1800000000000")
        XCTAssertGreaterThan(signature.count, 50)
        XCTAssertLessThan(signature.count, 8192)
    }
    func testCookieDomainBoundaryAndCredentials() throws {
        // 合成Cookie，仅验证边界，不包含真实凭据。
        let platform = ExpressPlatform.taobao
        XCTAssertTrue(platform.accepts(domain: ".taobao.com"))
        XCTAssertTrue(platform.accepts(domain: "login.m.taobao.com"))
        XCTAssertFalse(platform.accepts(domain: "eviltaobao.com"))
        XCTAssertFalse(platform.accepts(domain: "taobao.com.example.org"))
        let good = try ["cookie2", "unb"].map { name -> ExpressCookie in
            ExpressCookie(try XCTUnwrap(HTTPCookie(properties: [.name: name, .value: "synthetic", .domain: ".taobao.com", .path: "/"])))
        }
        XCTAssertTrue(platform.hasCredential(good))
        XCTAssertFalse(platform.hasCredential(Array(good.prefix(1))))
        XCTAssertFalse(ExpressPlatform.pdd.hasCredential(good))
        XCTAssertEqual(ExpressPlatform.allCases.count, 4)
    }
    func testRealRedactedTaobaoIdentity() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "express_taobao_identity_redacted", withExtension: "json"))
        let object = try ExpressParser.object(Data(contentsOf: url))
        XCTAssertEqual(try ExpressParser.identity(object, platform: .taobao), "<身份码>")
        XCTAssertThrowsError(try ExpressParser.identity(["data": [:]], platform: .taobao))
        XCTAssertThrowsError(try ExpressParser.object(Data("[]".utf8)))
    }
    func testPddMergeAndMalformedResponses() throws {
        // 合成响应，验证多源合并，不能证明真实平台可用。
        let assistant: [String: Any] = ["result": ["track_info_list": [
            ["tracking_number": "synthetic-parcel", "goods_name": "合成商品", "pick_code": "12***", "status_type_desc": "待取件"],
            ["tracking_number": "", "status_type": 100]
        ]]]
        let station: [String: Any] = ["result": ["combine_list": [["company_name": "合成驿站", "combine_track_list": [
            ["tracking_number": "synthetic-parcel", "pick_code": "合成取件码"]
        ]]]]]
        let (first, rawCount) = try ExpressParser.pddAssistant(assistant)
        XCTAssertEqual(rawCount, 2)
        XCTAssertEqual(first.first?.pickupCode, "")
        XCTAssertEqual(first.first?.station, "")
        let merged = ExpressParser.merge(first, try ExpressParser.pddStation(station))
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].pickupCode, "合成取件码")
        XCTAssertEqual(merged[0].summary, "合成商品")
        XCTAssertEqual(merged[0].station, "合成驿站")
        XCTAssertEqual(merged[0].status, "待取件")
        XCTAssertThrowsError(try ExpressParser.pddAssistant([:]))
        XCTAssertThrowsError(try ExpressParser.pddStation([:]))
        XCTAssertThrowsError(try ExpressParser.taobaoParcels([:]))
        XCTAssertThrowsError(try ExpressParser.sfParcels(["success": true]))
    }
    func testWaybillRejectsScannerURLsAndMaskedValues() {
        // 合成面单输入，不使用真实运单号。
        XCTAssertEqual(ExpressWaybill.normalized("  synthetic123\n"), "SYNTHETIC123")
        XCTAssertNil(ExpressWaybill.normalized("https://example.invalid/SYNTHETIC123"))
        XCTAssertNil(ExpressWaybill.normalized("SYN***123"))
        XCTAssertNil(ExpressWaybill.normalized("ABC"))
    }

    func testEmptyListsAndCodeExtraction() throws {
        // 合成结构测试；明确空数组才算空结果。
        XCTAssertEqual(try ExpressParser.pddStation(["result": ["combine_list": []]]), [])
        XCTAssertEqual(try ExpressParser.sfParcels(["obj": []]), [])
        XCTAssertEqual(try ExpressParser.taobaoParcels(["data": ["data": ["stationPackageAssembleList": []]]]), [])
        XCTAssertEqual(try ExpressParser.identity(["result": ["identification_code": "synthetic"]], platform: .pdd), "synthetic")
        XCTAssertEqual(try ExpressParser.identity(["obj": "synthetic"], platform: .sf), "synthetic")
        XCTAssertEqual(try ExpressParser.identity(["result": ["identityCode": "synthetic"]], platform: .jd), "synthetic")
        XCTAssertThrowsError(try ExpressParser.identity(["obj": ""], platform: .sf))
    }
}
