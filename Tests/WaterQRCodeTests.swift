import XCTest
@testable import SchedR

/// 饮水机二维码解析：取设备码，拒绝水卡码/未开通/已解绑。
///
/// 与上游 `parseWaterQr` 对齐：有 `cd=` 取它；没有但整串是 20 位以上字母数字也当设备码；
/// `cd` 全 0 表示已解绑；带 `ka` 不带 `cd` 是水卡码。
final class WaterQRCodeTests: XCTestCase {

    func testParsesCdFromURL() {
        guard case .success(let parsed) = WaterQRCode.parse(
            "https://q.ujing.com.cn/water/index.html?cd=ABCD1234EFGH5678&moduleId=7"
        ) else { return XCTFail("应解析成功") }
        XCTAssertEqual(parsed.deviceCode, "ABCD1234EFGH5678")
        XCTAssertEqual(parsed.moduleID, "7")
    }

    func testDefaultsModuleID() {
        guard case .success(let parsed) = WaterQRCode.parse("?cd=ABC123") else {
            return XCTFail("应解析成功")
        }
        XCTAssertEqual(parsed.moduleID, "7", "默认 moduleId 是 7")
    }

    /// 裸设备码（20 位以上字母数字）
    func testParsesBareDeviceCode() {
        let bare = "ABCD1234EFGH5678IJKL"
        guard case .success(let parsed) = WaterQRCode.parse(bare) else {
            return XCTFail("应解析成功")
        }
        XCTAssertEqual(parsed.deviceCode, bare)
    }

    func testRejectsCardCode() {
        guard case .failure(let error) = WaterQRCode.parse("https://x/ka?num=1") else {
            return XCTFail("水卡码应被拒绝")
        }
        XCTAssertEqual(error, .cardCode)
    }

    func testRejectsUnboundDevice() {
        guard case .failure(let error) = WaterQRCode.parse("?cd=000000000000") else {
            return XCTFail("全 0 设备码应判解绑")
        }
        XCTAssertEqual(error, .unbound)
    }

    func testRejectsMissingDevice() {
        guard case .failure(let error) = WaterQRCode.parse("https://x/nothing") else {
            return XCTFail("无设备码应报错")
        }
        XCTAssertEqual(error, .missingDevice)
    }

    func testRejectsEmpty() {
        guard case .failure = WaterQRCode.parse("   ") else {
            return XCTFail("空串应报错")
        }
    }

    func testErrorMessagesAreReadable() {
        XCTAssertEqual(
            WaterQRCode.Failure.cardCode.errorDescription,
            "这是水卡二维码，请到水卡管理里完成绑定"
        )
        XCTAssertNotNil(WaterQRCode.Failure.missingDevice.errorDescription)
        XCTAssertNotNil(WaterQRCode.Failure.unbound.errorDescription)
    }
}
