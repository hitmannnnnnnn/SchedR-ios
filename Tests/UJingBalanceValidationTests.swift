import XCTest
@testable import TGYou

final class UJingBalanceValidationTests: XCTestCase {
    // 合成数据：验证非法响应不会显示为零余额。
    func testMissingAmountsAreNotZero() {
        XCTAssertNil(UJingModels.balance(.init(code: 0, message: "", data: [:])))
        XCTAssertNil(UJingModels.balance(.init(code: 0, message: "", data: ["rechargeBalance": false, "giftBalance": 0, "channelBalance": 0])))
    }

    // 合成数据：真实零余额与字符串金额仍可识别。
    func testExplicitAmounts() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: ["rechargeBalance": "0", "giftBalance": "0", "channelBalance": "0"])
        XCTAssertEqual(UJingModels.balance(result)?.totalFen, 0)
    }
}
