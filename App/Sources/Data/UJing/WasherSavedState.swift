import Foundation
import CryptoKit

struct SavedWasher: Codable, Identifiable, Equatable {
    var id: String
    var qr: String
    var name: String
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
        JsonFileStore.read(WasherSavedState.self, from: file(account: account)) ?? WasherSavedState()
    }
    @discardableResult func save(_ value: WasherSavedState, account: UJingAccount) -> Bool {
        JsonFileStore.write(value, to: file(account: account))
    }
}
