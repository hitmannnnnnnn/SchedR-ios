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
    func testLegacyIdentifierNameMigratesWithoutChangingDeviceOrQR() throws {
        // 合成旧版本记录，缺少 customName 字段，验证兼容与无损迁移。
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WasherSavedStore(directory: directory)
        let account = UJingAccount()
        let data = Data("{\"favorites\":[{\"id\":\"synthetic-device\",\"qr\":\"synthetic-qr\",\"name\":\"洗衣机（synthetic-device）\"}]}".utf8)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: store.file(account: account))
        let loaded = store.load(account: account)
        XCTAssertEqual(loaded.favorites.first?.displayName, "常用洗衣机 1")
        XCTAssertEqual(loaded.favorites.first?.id, "synthetic-device")
        XCTAssertEqual(loaded.favorites.first?.qr, "synthetic-qr")
        XCTAssertEqual(store.load(account: account), loaded)
    }
    func testManualNameSurvivesAutomaticNameUpdate() {
        // 合成本地别名，模拟之后收到平台名称。
        var favorite = SavedWasher(id: "synthetic", qr: "synthetic", name: "常用洗衣机 1", customName: "我的洗衣机")
        favorite.name = "平台返回的名称"
        XCTAssertEqual(favorite.displayName, "我的洗衣机")
    }

    func testAccountIdentityDoesNotAppearInFileName() {
        // 合成账户标识，仅验证缓存键不写明文。
        var account = UJingAccount(); account.mobile = "synthetic-account"
        let url = WasherSavedStore().file(account: account)
        XCTAssertFalse(url.lastPathComponent.contains(account.mobile))
    }
}
