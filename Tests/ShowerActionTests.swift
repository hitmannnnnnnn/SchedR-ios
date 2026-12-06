import XCTest
@testable import SchedR

/// 洗浴激活：三条硬规则（秒、必须带 storeId、6 位码）与「已激活」按成功处理。
///
/// 这些规则都是上游用 2030301 这类错误码换来的经验，写错就会「点了没反应」，
/// 而这一操作是**扣余额**的，所以必须有测试钉住请求体。
final class ShowerActionTests: XCTestCase {

    // MARK: - 用水码校验

    func testAcceptsSixDigitCode() {
        XCTAssertEqual(ShowerAction.validateCode("123456"), "123456")
        XCTAssertEqual(ShowerAction.validateCode(" 654321 "), "654321")
    }

    func testRejectsWrongLengthOrNonNumeric() {
        XCTAssertNil(ShowerAction.validateCode("12345"))
        XCTAssertNil(ShowerAction.validateCode("1234567"))
        XCTAssertNil(ShowerAction.validateCode("12345a"))
        XCTAssertNil(ShowerAction.validateCode(""))
    }

    // MARK: - 请求体

    /// activateTime 单位是秒；传小时会被服务端拒绝（2030301）
    func testActivatePayloadUsesSeconds() {
        let payload = ShowerAction.activatePayload(
            subjectID: 38057, storeID: "s1", code8: "12345678", hours: 2
        )
        XCTAssertEqual(payload["activateTime"] as? Int, 7200)
        XCTAssertEqual(payload["force"] as? Int, 1)
        XCTAssertEqual(payload["storeId"] as? String, "s1")
        XCTAssertEqual(payload["code"] as? String, "12345678")
        XCTAssertEqual(payload["serviceSubjectId"] as? Int, 38057)
        XCTAssertNil(payload["hours"], "不能带 hours 字段")
    }

    /// 取消必须带 storeId，否则 2030301
    func testCancelPayloadCarriesStoreID() {
        let payload = ShowerAction.cancelPayload(
            subjectID: 38057, storeID: "s9", code8: "12345678"
        )
        XCTAssertEqual(payload["storeId"] as? String, "s9")
        XCTAssertEqual(payload["code"] as? String, "12345678")
    }

    // MARK: - 前置条件

    func testCanActivateRequiresCodeAndStore() {
        XCTAssertTrue(ShowerAction.canActivate(code8: "12345678", storeID: "s1"))
        XCTAssertFalse(ShowerAction.canActivate(code8: "", storeID: "s1"))
        XCTAssertFalse(ShowerAction.canActivate(code8: "12345678", storeID: ""))
    }

    // MARK: - 结果解读

    func testAlreadyActiveCountsAsSuccess() {
        let result = UJingAPI.UJingResult(
            code: ShowerAction.alreadyActiveCode, message: "", data: nil
        )
        let outcome = ShowerAction.describeActivate(result, hours: 2)
        XCTAssertTrue(outcome.ok)
        XCTAssertTrue(outcome.text.contains("已处于激活状态"))
    }

    func testSuccessMentionsHours() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: nil)
        let outcome = ShowerAction.describeActivate(result, hours: 3)
        XCTAssertTrue(outcome.ok)
        XCTAssertTrue(outcome.text.contains("3 小时"))
    }

    func testFailureKeepsServerMessage() {
        let result = UJingAPI.UJingResult(code: 2030301, message: "参数错误", data: nil)
        let outcome = ShowerAction.describeActivate(result, hours: 2)
        XCTAssertFalse(outcome.ok)
        XCTAssertTrue(outcome.text.contains("参数错误"))
    }

    // MARK: - 时长夹取

    func testClampHours() {
        XCTAssertEqual(ShowerAction.clampHours(0), 1)
        XCTAssertEqual(ShowerAction.clampHours(99), 6)
        XCTAssertEqual(ShowerAction.clampHours(3), 3)
        XCTAssertEqual(ShowerAction.clampHours(5, min: 2, max: 4), 4)
    }
}
