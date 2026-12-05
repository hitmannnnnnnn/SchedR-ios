import Foundation

/// U净 登录态与常用信息。
///
/// 单独存一份，与教务、学习通的凭据互不干扰：U净 是消费类账号，
/// 与学号体系无关，混在一起会在退出登录时误清。
struct UJingAccount: Codable, Equatable {
    var token: String = ""
    var mobile: String = ""
    var nick: String = ""
    var userID: Int64 = 0
    var serviceSubjectID: Int = UJingAPI.defaultSubjectID
    var college: String = ""
    var loginAt: Int64 = 0
    /// 余额（分）。-1 表示未知/未拉取
    var balanceFen: Int64 = -1
    var balanceAt: Int64 = 0

    var loggedIn: Bool { !token.isEmpty }

    /// 余额文本，未知时显示「—」
    var balanceText: String {
        guard balanceFen >= 0 else { return "—" }
        return String(format: "%.2f 元", Double(balanceFen) / 100.0)
    }

    enum CodingKeys: String, CodingKey {
        case token, mobile, nick
        case userID = "userId"
        case serviceSubjectID = "serviceSubjectId"
        case college, loginAt, balanceFen, balanceAt
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        token = try container.decodeIfPresent(String.self, forKey: .token) ?? ""
        mobile = try container.decodeIfPresent(String.self, forKey: .mobile) ?? ""
        nick = try container.decodeIfPresent(String.self, forKey: .nick) ?? ""
        userID = try container.decodeIfPresent(Int64.self, forKey: .userID) ?? 0
        serviceSubjectID = try container.decodeIfPresent(Int.self, forKey: .serviceSubjectID)
            ?? UJingAPI.defaultSubjectID
        college = try container.decodeIfPresent(String.self, forKey: .college) ?? ""
        loginAt = try container.decodeIfPresent(Int64.self, forKey: .loginAt) ?? 0
        balanceFen = try container.decodeIfPresent(Int64.self, forKey: .balanceFen) ?? -1
        balanceAt = try container.decodeIfPresent(Int64.self, forKey: .balanceAt) ?? 0
    }
}

/// U净 的本地存储。
final class UJingStore {
    private let accountFile: URL
    private let favFile: URL
    private let devicesFile: URL
    private let storesFile: URL
    private let lock = NSLock()

    init(directory: URL = AppPaths.container) {
        accountFile = directory.appendingPathComponent("ujing_account.json")
        favFile = directory.appendingPathComponent("ujing_washer_favs.json")
        devicesFile = directory.appendingPathComponent("ujing_devices.json")
        storesFile = directory.appendingPathComponent("ujing_washer_stores.json")
    }

    // MARK: - 登录态

    func account() -> UJingAccount {
        lock.lock()
        defer { lock.unlock() }
        return JsonFileStore.read(UJingAccount.self, from: accountFile) ?? UJingAccount()
    }

    func updateAccount(_ transform: (inout UJingAccount) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var account = JsonFileStore.read(UJingAccount.self, from: accountFile) ?? UJingAccount()
        transform(&account)
        JsonFileStore.write(account, to: accountFile)
    }

    /// 退出登录：清 token 与余额，**保留手机号**方便下次登录
    func logout() {
        updateAccount { account in
            account.token = ""
            account.balanceFen = -1
            account.balanceAt = 0
            account.loginAt = 0
        }
    }

    // MARK: - 收藏与绑定

    func favourites() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(JsonFileStore.read([String].self, from: favFile) ?? [])
    }

    func saveFavourites(_ ids: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.write(ids.sorted(), to: favFile)
    }

    /// 设备绑定关系（结构由界面决定，这里只做原样读写）
    func devicesRaw() -> String {
        (try? String(contentsOf: devicesFile, encoding: .utf8)) ?? ""
    }

    func saveDevicesRaw(_ raw: String) {
        try? Data(raw.utf8).write(to: devicesFile, options: .atomic)
    }

    /// 洗衣房列表缓存（原始 JSON，字段改了不用两边同步改）
    func storesCacheRaw() -> String {
        (try? String(contentsOf: storesFile, encoding: .utf8)) ?? ""
    }

    func saveStoresCacheRaw(_ raw: String) {
        try? Data(raw.utf8).write(to: storesFile, options: .atomic)
    }
}
