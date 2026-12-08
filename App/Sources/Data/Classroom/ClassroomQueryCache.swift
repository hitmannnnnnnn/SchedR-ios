import Foundation
import CryptoKit

/// 按账号、学校、校区和绝对日期保存成功快照，读取不会延长有效期。
actor ClassroomQueryCache {
    static let shared = ClassroomQueryCache()
    static let lifetime: TimeInterval = 3600

    struct Key: Encodable {
        let school: String
        let account: String
        let campus: String
        let date: String
        let period: Int
        let week: Int
        let page: Int
        var term: String = ""

        var digest: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let data = (try? encoder.encode(self)) ?? Data()
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
    }

    struct Snapshot: Codable {
        var page: FreeClassroom.Page
        let fetchedAt: Date
        func isFresh(at now: Date) -> Bool {
            let age = now.timeIntervalSince(fetchedAt)
            return age >= 0 && age < ClassroomQueryCache.lifetime
        }
    }

    private let file: URL
    private var snapshots: [String: Snapshot]

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("classroom_query_cache_v1.json")
        snapshots = JsonFileStore.read([String: Snapshot].self, from: file) ?? [:]
    }

    func fetch(key: Key, force: Bool = false, now: Date? = nil,
               loader: @Sendable () async throws -> FreeClassroom.Page) async throws -> Snapshot {
        let digest = key.digest
        snapshots = snapshots.filter { $0.value.isFresh(at: now ?? Date()) }
        if !force, let cached = snapshots[digest] { return cached }
        if force {
            snapshots.removeValue(forKey: digest)
            _ = JsonFileStore.write(snapshots, to: file)
        }
        let page = try await loader()
        // 没有节次的今天页、失败和登录提示均不作为一小时快照。
        let result = Snapshot(page: page, fetchedAt: now ?? Date())
        if page.querySucceeded && !page.needsLogin && !page.sections.isEmpty {
            snapshots[digest] = result
            if !JsonFileStore.write(snapshots, to: file) {
                var failedSave = result
                failedSave.page.note += (page.note.isEmpty ? "" : "；") + "本地缓存保存失败"
                return failedSave
            }
        } else {
            snapshots.removeValue(forKey: digest)
            _ = JsonFileStore.write(snapshots, to: file)
        }
        return result
    }
}
