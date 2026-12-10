import XCTest
@testable import TGYou

final class WasherSavedStateTests: XCTestCase {
    func testDraftAndFavoritesSurviveReopening() throws {
        // 合成设备、账号和订单，不是真实抓包或真实用户资料。
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var account = UJingAccount(); account.userID = 1
        let draft = WasherDraft(orderID: "synthetic-order", qr: "synthetic-qr",
                                device: WasherOrder.Device(deviceID: "synthetic-device"),
                                program: WasherOrder.Program(id: 1, name: "合成套餐", priceFen: 300, minutes: 30),
                                addons: ["synthetic-addon": 2])
        let saved = WasherSavedState(favorites: [.init(id: "synthetic-device", qr: "synthetic-qr", name: "合成洗衣机")], draft: draft)
        XCTAssertTrue(WasherSavedStore(directory: directory).save(saved, account: account))
        XCTAssertEqual(WasherSavedStore(directory: directory).load(account: account), saved)
        var other = account; other.userID = 2
        XCTAssertEqual(WasherSavedStore(directory: directory).load(account: other), WasherSavedState())
    }
    func testAccountIdentityDoesNotAppearInFileName() {
        // 合成账户标识，仅验证缓存键不写明文。
        var account = UJingAccount(); account.mobile = "synthetic-account"
        let url = WasherSavedStore().file(account: account)
        XCTAssertFalse(url.lastPathComponent.contains(account.mobile))
    }
}
