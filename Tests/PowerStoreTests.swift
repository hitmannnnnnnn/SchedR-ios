import XCTest
@testable import SchedR

/// 电费配置的持久化与派生状态。
///
/// 重点验证**与 Kotlin 的 JSON 键兼容性**：这两端共用同一个 `power.json` 格式，
/// 任何键名不一致都会让老数据读不出来。
final class PowerStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-power-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeConfig() -> PowerConfig {
        var config = PowerConfig()
        config.account = "2021001"
        config.passwordEnc = "enc"
        config.campusId = "c1"
        config.campusName = "本校"
        config.buildingId = "b1"
        config.buildingName = "10号楼"
        config.floorId = "f1"
        config.floorName = "5层"
        config.roomId = "r1"
        config.roomName = "501"
        config.token = "tok"
        config.tokenAt = 1_700_000_000_000
        config.airUser = "示例苑_10号楼_501"
        config.airID = "DY-1000-0501"
        config.airMoney = "12.5"
        config.battery = "137.78"
        config.deviceName = "501宿舍"
        config.deviceCode = "E-7772-006445"
        config.meterAt = 1_700_000_900_000
        return config
    }

    // MARK: - 兼容性

    func testDecodesKotlinJSONKeys() throws {
        // 键名取自 Kotlin PowerStore.save()，逐字复制
        let json = """
        {
          "account":"2021001","passwordEnc":"enc",
          "campusId":"c1","campusName":"本校",
          "buildingId":"b1","buildingName":"10号楼",
          "floorId":"f1","floorName":"5层",
          "roomId":"r1","roomName":"501",
          "token":"tok","tokenAt":1700000000000,
          "airUser":"示例苑_10号楼_501","airId":"DY-1000-0501","airMoney":"12.5",
          "battery":"137.78","deviceName":"501宿舍",
          "deviceCode":"E-7772-006445","meterAt":1700000900000
        }
        """
        let config = try JSONDecoder().decode(PowerConfig.self, from: Data(json.utf8))

        XCTAssertEqual(config.account, "2021001")
        XCTAssertEqual(config.roomName, "501")
        XCTAssertEqual(config.token, "tok")
        XCTAssertEqual(config.tokenAt, 1_700_000_000_000)
        // 关键：Kotlin 用的键是 airId，Swift 属性是 airID
        XCTAssertEqual(config.airID, "DY-1000-0501")
        XCTAssertEqual(config.airMoney, "12.5")
        XCTAssertEqual(config.meterAt, 1_700_000_900_000)
    }

    func testEncodesWithKotlinCompatibleKeys() throws {
        let data = try JSONEncoder().encode(makeConfig())
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(object["airId"] as? String, "DY-1000-0501", "写出的键必须是 airId")
        XCTAssertNil(object["airID"], "不能写出 Swift 风格的 airID")
        XCTAssertEqual(object["campusId"] as? String, "c1")
        XCTAssertNotNil(object["meterAt"])
    }

    func testMissingFieldsFallBackToDefaults() throws {
        let config = try JSONDecoder().decode(
            PowerConfig.self, from: Data(#"{"account":"x"}"#.utf8)
        )
        XCTAssertEqual(config.account, "x")
        XCTAssertEqual(config.campusId, "")
        XCTAssertEqual(config.tokenAt, 0)
        XCTAssertFalse(config.bound)
        XCTAssertFalse(config.airBound)
    }

    // MARK: - 存储

    func testStoreRoundTrip() {
        let store = PowerStore(directory: directory)
        let config = makeConfig()
        store.save(config)
        XCTAssertEqual(store.load(), config)
    }

    func testMissingFileReturnsDefault() {
        let store = PowerStore(directory: directory)
        XCTAssertEqual(store.load(), PowerConfig())
    }

    func testCorruptFileReturnsDefault() throws {
        try Data("not json".utf8).write(to: directory.appendingPathComponent("power.json"))
        let store = PowerStore(directory: directory)
        XCTAssertEqual(store.load(), PowerConfig())
    }

    func testUpdatePersistsChanges() {
        let store = PowerStore(directory: directory)
        store.update { $0.account = "a1" }
        store.update { $0.battery = "99.9" }
        let loaded = store.load()
        XCTAssertEqual(loaded.account, "a1", "两次 update 都要保留")
        XCTAssertEqual(loaded.battery, "99.9")
    }

    func testClear() {
        let store = PowerStore(directory: directory)
        store.save(makeConfig())
        store.clear()
        XCTAssertEqual(store.load(), PowerConfig())
    }

    // MARK: - 派生状态

    func testBoundRequiresAllFourLevels() {
        var config = PowerConfig()
        config.campusId = "c"
        config.buildingId = "b"
        config.floorId = "f"
        XCTAssertFalse(config.bound, "缺房间不算绑定完成")
        config.roomId = "r"
        XCTAssertTrue(config.bound)
    }

    func testReadyRequiresCredentialsAndBinding() {
        var config = PowerConfig()
        config.account = "a"
        XCTAssertFalse(config.ready, "没密码不算就绪")
        config.passwordEnc = "e"
        XCTAssertFalse(config.ready, "没绑定房间不算就绪")
        config.campusId = "c"
        config.buildingId = "b"
        config.floorId = "f"
        config.roomId = "r"
        XCTAssertTrue(config.ready)
    }

    func testPlaceJoinsBuildingAndRoom() {
        var config = PowerConfig()
        config.buildingName = "10号楼"
        config.roomName = "501"
        XCTAssertEqual(config.place, "10号楼 501")
        config.roomName = ""
        XCTAssertEqual(config.place, "10号楼")
    }

    func testNeedsLoginPolicy() {
        var config = PowerConfig()
        XCTAssertTrue(config.needsLogin(), "没有 token 必须登录")

        config.token = "t"
        config.tokenAt = 0
        XCTAssertTrue(config.needsLogin(), "tokenAt 为 0 视为无效")

        // 刚拿到
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        config.tokenAt = Int64(now.timeIntervalSince1970 * 1000)
        XCTAssertFalse(config.needsLogin(now: now))

        // 59 天后仍在有效期内（上游实测 70 天，这里留 10 天余量）
        XCTAssertFalse(config.needsLogin(now: now.addingTimeInterval(59 * 86400)))
        // 61 天后主动重登
        XCTAssertTrue(config.needsLogin(now: now.addingTimeInterval(61 * 86400)))
    }
}
