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
        // 目录已增加真实容量版本，旧版已剔除条目的快照不能继续复用。
        var catalogRevision: Int = 2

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

    /// 展示索引只在快照变化时生成一次，不写入磁盘，也不延长原始有效期。
    struct PreparedSnapshot {
        let page: FreeClassroom.Page
        let rowsByBuilding: [String: [FreeClassroom.RoomRow]]
        let buildings: [FreeClassroom.Building]
        let fetchedAt: Date
    }

    private let file: URL
    private var snapshots: [String: Snapshot]
    private var prepared: [String: PreparedSnapshot] = [:]

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("classroom_query_cache_v1.json")
        snapshots = JsonFileStore.read([String: Snapshot].self, from: file) ?? [:]
    }

    func cachedPrepared(key: Key, now: Date = Date()) -> PreparedSnapshot? {
        let digest = key.digest
        guard let snapshot = snapshots[digest], snapshot.isFresh(at: now) else {
            prepared.removeValue(forKey: digest)
            return nil
        }
        return prepare(snapshot, digest: digest)
    }

    /// 缓存命中绕过网络串行队列；未命中才排队，并在轮到后再次检查缓存。
    func fetchPrepared(key: Key, force: Bool = false,
                       gate: ClassroomQueryGate = .shared,
                       loader: @escaping @Sendable () async throws -> FreeClassroom.Page) async throws -> PreparedSnapshot {
        if !force, let hit = cachedPrepared(key: key) { return hit }
        let snapshot = try await gate.run {
            try await self.fetch(key: key, force: force, loader: loader)
        }
        return prepare(snapshot, digest: key.digest)
    }

    private func prepare(_ snapshot: Snapshot, digest: String) -> PreparedSnapshot {
        if let hit = prepared[digest], hit.fetchedAt == snapshot.fetchedAt { return hit }
        let page = snapshot.page.groupingUnconfirmedRooms()
        let value = PreparedSnapshot(page: page, rowsByBuilding: Dictionary(grouping: page.roomRows, by: \.building),
                                     buildings: page.buildingOptions, fetchedAt: snapshot.fetchedAt)
        if page.querySucceeded && !page.needsLogin && !page.sections.isEmpty { prepared[digest] = value }
        return value
    }

    func fetch(key: Key, force: Bool = false, now: Date? = nil,
               loader: @Sendable () async throws -> FreeClassroom.Page) async throws -> Snapshot {
        let digest = key.digest
        snapshots = snapshots.filter { $0.value.isFresh(at: now ?? Date()) }
        prepared = prepared.filter { snapshots[$0.key] != nil }
        if !force, let cached = snapshots[digest] { return cached }
        if force {
            snapshots.removeValue(forKey: digest)
            prepared.removeValue(forKey: digest)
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
