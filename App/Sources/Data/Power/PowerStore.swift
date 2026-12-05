import Foundation

/// 电费查询的本地配置。
///
/// 与 Kotlin `PowerStore.Config` **字段名逐字一致** —— 这个文件会被两端共用格式，
/// 改名会读不出老数据。
///
/// 层级 id 全部存服务端返回的 `value`，不能存房间号文本：
/// 手填房间号会命中另一个 MQTT 设备，读数恒为 0（上游实测结论）。
struct PowerConfig: Codable, Equatable {
    /// ★ 必须显式声明：Swift 属性名是 `airID`，而 Kotlin 写出的 JSON 键是 `airId`。
    ///   靠 Codable 自动合成会写成 `airID`，导致读不出老数据。
    enum CodingKeys: String, CodingKey {
        case account, passwordEnc
        case campusId, campusName, buildingId, buildingName, floorId, floorName
        case roomId, roomName
        case token, tokenAt
        case airUser
        case airID = "airId"
        case airMoney
        case battery, deviceName, deviceCode, meterAt
    }

    var account: String = ""
    /// 密码密文（AES-GCM，见 Crypto）
    var passwordEnc: String = ""

    var campusId: String = ""
    var campusName: String = ""
    var buildingId: String = ""
    var buildingName: String = ""
    var floorId: String = ""
    var floorName: String = ""
    var roomId: String = ""
    var roomName: String = ""

    /// 会话凭证，70 天过期；明文存（只是会话凭证，不像密码那样敏感）
    var token: String = ""
    /// 拿到 token 的时间戳（毫秒）
    var tokenAt: Int64 = 0

    /// 空调宿舍标识，形如「示例苑_示例苑10号楼_501」
    var airUser: String = ""
    /// 空调宿舍 id，形如「DY-1000-0501」
    var airID: String = ""
    var airMoney: String = ""

    /// 上一次读到的表读数
    var battery: String = ""
    var deviceName: String = ""
    var deviceCode: String = ""
    var meterAt: Int64 = 0

    // MARK: - 派生状态

    /// 四层都选完了
    var bound: Bool {
        !campusId.isEmpty && !buildingId.isEmpty && !floorId.isEmpty && !roomId.isEmpty
    }

    /// 有账号密码且绑定完房间，可以查电费
    var ready: Bool {
        !account.isEmpty && !passwordEnc.isEmpty && bound
    }

    /// 空调账号绑好了
    var airBound: Bool {
        !airID.isEmpty && !airUser.isEmpty
    }

    /// 「示例苑10号楼 501」这种展示文案
    var place: String {
        [buildingName, roomName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// token 是否需要重新登录。
    ///
    /// 上游注释给的实测有效期是 70 天，这里留 10 天余量：
    /// 超过 60 天就主动重登，避免用户正好卡在过期边界上。
    func needsLogin(now: Date = Date(), validityDays: Int = 60) -> Bool {
        if token.isEmpty { return true }
        if tokenAt <= 0 { return true }
        let issued = Date(timeIntervalSince1970: Double(tokenAt) / 1000)
        let age = now.timeIntervalSince(issued)
        return age > Double(validityDays) * 86400
    }
}

// MARK: - Codable（缺字段按默认值兜底，与 Kotlin 的 optString 行为一致）

private extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        guard let decoded = try? decodeIfPresent(T.self, forKey: key) else { return fallback }
        return decoded ?? fallback
    }
}

extension PowerConfig {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PowerConfig()
        account = container.value(.account, defaults.account)
        passwordEnc = container.value(.passwordEnc, defaults.passwordEnc)
        campusId = container.value(.campusId, defaults.campusId)
        campusName = container.value(.campusName, defaults.campusName)
        buildingId = container.value(.buildingId, defaults.buildingId)
        buildingName = container.value(.buildingName, defaults.buildingName)
        floorId = container.value(.floorId, defaults.floorId)
        floorName = container.value(.floorName, defaults.floorName)
        roomId = container.value(.roomId, defaults.roomId)
        roomName = container.value(.roomName, defaults.roomName)
        token = container.value(.token, defaults.token)
        tokenAt = container.value(.tokenAt, defaults.tokenAt)
        airUser = container.value(.airUser, defaults.airUser)
        airID = container.value(.airID, defaults.airID)
        airMoney = container.value(.airMoney, defaults.airMoney)
        battery = container.value(.battery, defaults.battery)
        deviceName = container.value(.deviceName, defaults.deviceName)
        deviceCode = container.value(.deviceCode, defaults.deviceCode)
        meterAt = container.value(.meterAt, defaults.meterAt)
    }
}

/// 电费配置的本地存储（独立 JSON，不塞进主设置里）。
final class PowerStore {
    private let file: URL
    private let lock = NSLock()

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("power.json")
    }

    func load() -> PowerConfig {
        lock.lock()
        defer { lock.unlock() }
        return JsonFileStore.read(PowerConfig.self, from: file) ?? PowerConfig()
    }

    func save(_ config: PowerConfig) {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.write(config, to: file)
    }

    /// 改一部分字段并落盘
    @discardableResult
    func update(_ transform: (inout PowerConfig) -> Void) -> PowerConfig {
        lock.lock()
        var config = JsonFileStore.read(PowerConfig.self, from: file) ?? PowerConfig()
        transform(&config)
        JsonFileStore.write(config, to: file)
        lock.unlock()
        return config
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.remove(file)
    }
}
