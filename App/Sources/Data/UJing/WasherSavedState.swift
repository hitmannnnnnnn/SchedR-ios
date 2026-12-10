import Foundation
import CryptoKit

struct SavedWasher: Codable, Identifiable, Equatable {
    var id: String
    var qr: String
    var name: String
    var customName: String? = nil
    var displayName: String { customName ?? name }

    /// 这是本机别名，不冒充平台返回的设备名称。
    static func nextLocalName(in favorites: [SavedWasher]) -> String {
        let used = Set(favorites.map(\.displayName) + favorites.map(\.name))
        var number = 1
        while used.contains("常用洗衣机 \(number)") { number += 1 }
        return "常用洗衣机 \(number)"
    }
}
struct WasherDraft: Codable, Equatable {
    var orderID: String
    var qr: String
    var device: WasherOrder.Device?
    var program: WasherOrder.Program?
    var addons: [String: Int]
}
struct WasherSavedState: Codable, Equatable {
    var favorites: [SavedWasher] = []
    var draft: WasherDraft?
}
struct WasherSavedStore {
    let directory: URL
    init(directory: URL = AppPaths.container) { self.directory = directory }
    func file(account: UJingAccount) -> URL {
        let identity = "\(account.serviceSubjectID)|\(account.userID)|\(account.mobile)"
        let key = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("washer-\(key).json")
    }
    func load(account: UJingAccount) -> WasherSavedState {
        var value = JsonFileStore.read(WasherSavedState.self, from: file(account: account)) ?? WasherSavedState()
        var changed = false
        for index in value.favorites.indices {
            let favorite = value.favorites[index]
            if favorite.name.isEmpty || favorite.name == "洗衣机（\(favorite.id)）" {
                value.favorites[index].name = SavedWasher.nextLocalName(in: value.favorites)
                changed = true
            }
        }
        if changed { save(value, account: account) }
        return value
    }
    @discardableResult func save(_ value: WasherSavedState, account: UJingAccount) -> Bool {
        JsonFileStore.write(value, to: file(account: account))
    }
}
