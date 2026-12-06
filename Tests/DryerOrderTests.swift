import XCTest
@testable import SchedR

/// 吹风机下单：扫码 / 机位 / 档位解析与支付结果判定。
///
/// 关键点与洗衣一致：支付结果必须三分类。吹风机在上游**只走支付宝**，
/// 所以 iOS 上「拿到 orderInfo」是预期结果，不是异常 ——
/// 界面要据此说清「订单已建、支付做不了」，不能让用户以为已扣费。
final class DryerOrderTests: XCTestCase {

    func testParsesHub() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "deviceId": "hub-1",
            "createOrderEnabled": true,
            "status": 1,
        ])
        let hub = DryerOrder.hub(result)
        XCTAssertEqual(hub?.hubDeviceID, "hub-1")
        XCTAssertEqual(hub?.orderEnabled, true)
    }

    func testParsesHubReasonWhenDisabled() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "deviceId": "hub-2",
            "createOrderEnabled": false,
            "reason": "设备维护中",
        ])
        XCTAssertEqual(DryerOrder.hub(result)?.reason, "设备维护中")
    }

    func testMissingDeviceIDReturnsNil() {
        XCTAssertNil(DryerOrder.hub(UJingAPI.UJingResult(code: 0, message: "", data: [:])))
    }

    func testParsesUnits() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "devices": [
                ["subDeviceId": "sub-1", "name": "左", "status": 1, "deviceIndex": 1],
                ["subDeviceId": "sub-2", "name": "右", "status": 3, "deviceIndex": 2],
            ],
        ])
        let units = DryerOrder.units(result)
        XCTAssertEqual(units.count, 2)
        XCTAssertTrue(units[0].idle)
        XCTAssertFalse(units[1].idle)
        XCTAssertEqual(units[1].statusText, "使用中")
    }

    func testUnitsFallBackToSubDevicesKey() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "subDevices": [["deviceId": "sub-9", "status": 1]],
        ])
        XCTAssertEqual(DryerOrder.units(result).first?.id, "sub-9")
    }

    func testParsesPriceTagsAndDefault() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "workModelId": 22,
            "workModels": [
                ["id": 21, "name": "1 元 5 分钟", "price": 100, "time": 5],
                ["id": 22, "name": "2 元 10 分钟", "price": 200, "time": 10],
            ],
        ])
        let parsed = DryerOrder.priceTags(result)
        XCTAssertEqual(parsed.tags.count, 2)
        XCTAssertEqual(parsed.defaultID, 22)
        XCTAssertEqual(parsed.tags[1].priceText, "2.00 元")
    }

    func testCreatePayloadMatchesUpstream() {
        var unit = DryerOrder.Unit(id: "sub-1", name: "左", status: 1, index: 1)
        unit.status = 1
        let payload = DryerOrder.createPayload(
            hubDeviceID: "hub-1", unit: unit, priceTagID: 22
        )
        XCTAssertEqual(payload["hubDeviceId"] as? String, "hub-1")
        XCTAssertEqual(payload["subDeviceId"] as? String, "sub-1")
        XCTAssertEqual(payload["hubDeviceModelId"] as? Int, 1)
        XCTAssertEqual(payload["hubPriceTagId"] as? Int, 22)
    }

    // MARK: - 支付结果

    func testAlipayOrderInfoIsExpectedOnIOS() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "payInfo": ["orderInfo": "signed"],
        ])
        guard case .needsAlipay = DryerOrder.payOutcome(result) else {
            return XCTFail("吹风机只走支付宝，应判为需要支付宝")
        }
    }

    func testSkipPayIsPaid() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: ["skipPay": true])
        XCTAssertEqual(DryerOrder.payOutcome(result), .paid)
    }

    func testFailureKeepsCode() {
        let result = UJingAPI.UJingResult(code: 1002, message: "请求参数验证失败", data: nil)
        guard case .failed(let code, let message) = DryerOrder.payOutcome(result) else {
            return XCTFail("应判为失败")
        }
        XCTAssertEqual(code, 1002)
        XCTAssertEqual(message, "请求参数验证失败")
    }

    func testEmptySuccessNotPaid() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [:])
        guard case .failed = DryerOrder.payOutcome(result) else {
            return XCTFail("空结果不能当作已支付")
        }
    }
}
