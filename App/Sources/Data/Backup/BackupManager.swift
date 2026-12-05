import Foundation

/// 备份 / 恢复。
///
/// 格式与上游 `BackupManager.kt` 保持一致（同名同义的 manifest 字段），
/// 产物是 ZIP：
/// ```
/// manifest.json          {schemaVersion, appVersionName, createdAt, fileCount,
///                         includesAccounts, auto}
/// settings.json          ← 数据文件按相对路径存放
/// schedule_cache.json
/// ...
/// ```
///
/// 与 Android 的差异（有意为之）：
///  · Android 还要额外打包 `shared_prefs/`；iOS 的设置全部在 `settings.json` 里，
///    没有对应的独立目录，所以不涉及；
///  · `includeAccounts=false` 时排除 `settings.json` 与 `power.json`
///    （这两个文件中含有账号与加密密码）。
final class BackupManager {

    static let schemaVersion = 1
    static let maxFileBytes = 8 * 1024 * 1024
    static let maxTotalBytes = 60 * 1024 * 1024
    static let keepCount = 8

    struct Entry: Equatable {
        var url: URL
        var createdAt: Int64
        var sizeBytes: Int64
        var appVersion: String
        var schemaVersion: Int
        var fileCount: Int
        var includesAccounts: Bool
        var auto: Bool

        var title: String { auto ? "自动备份" : "手动备份" }
    }

    struct Outcome: Equatable {
        var ok: Bool
        var message: String
        var needRestart: Bool = false
    }

    enum BackupError: LocalizedError, Equatable {
        case nothingToBackUp
        case manifestMissing
        case schemaTooNew(Int)
        case unsafePath(String)
        case io(String)

        var errorDescription: String? {
            switch self {
            case .nothingToBackUp: return "没有可备份的数据"
            case .manifestMissing: return "这不是本 App 的备份（缺 manifest）"
            case .schemaTooNew(let version):
                // 注意：这里的 Self 指 BackupError 自身，取外层常量必须写全名
                return "备份来自更新的版本（schema \(version)），当前只支持到 \(BackupManager.schemaVersion)"
            case .unsafePath(let path): return "备份里含有不安全的路径：\(path)"
            case .io(let text): return text
            }
        }
    }

    private let container: URL
    private let appVersion: String
    private let lock = NSLock()
    /// 元数据的锁与主锁分开：`autoBackupIfNeeded` 会调用 `create`，
    /// 而 `create` 自己会拿主锁 —— NSLock 不可重入，共用一把锁会死锁。
    private let metaLock = NSLock()

    /// 自动备份的开关与上次执行时间
    struct Meta: Codable, Equatable {
        var autoEnabled: Bool = true
        var lastAutoAt: Int64 = 0
    }

    var backupsDirectory: URL {
        container.appendingPathComponent("backups", isDirectory: true)
    }

    private var metaFile: URL {
        container.appendingPathComponent("backup_meta.json")
    }

    init(container: URL = AppPaths.container, appVersion: String? = nil) {
        self.container = container
        self.appVersion = appVersion
            ?? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
            ?? "0.0"
    }

    // MARK: - 列表

    func list() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return listUnlocked()
    }

    private func listUnlocked() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: backupsDirectory, includingPropertiesForKeys: nil
        )) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "zip" }
            .compactMap { readEntry($0) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func readEntry(_ url: URL) -> Entry? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let entries = try? ZipArchive.read(data),
              let manifestEntry = entries.first(where: { $0.path == "manifest.json" }),
              let manifest = (try? JSONSerialization.jsonObject(with: manifestEntry.data))
                as? [String: Any] else { return nil }

        return Entry(
            url: url,
            createdAt: int64(manifest["createdAt"]) ?? Int64(Date().timeIntervalSince1970 * 1000),
            sizeBytes: Int64(data.count),
            appVersion: manifest["appVersionName"] as? String ?? "",
            schemaVersion: int(manifest["schemaVersion"]) ?? 0,
            fileCount: int(manifest["fileCount"]) ?? 0,
            includesAccounts: manifest["includesAccounts"] as? Bool ?? true,
            auto: manifest["auto"] as? Bool ?? false
        )
    }

    // MARK: - 备份

    @discardableResult
    func create(
        auto: Bool = false, includeAccounts: Bool = true, now: Date = Date()
    ) throws -> URL {
        lock.lock()
        defer { lock.unlock() }

        let files = collectFiles(includeAccounts: includeAccounts)
        guard !files.isEmpty else { throw BackupError.nothingToBackUp }

        var archiveEntries: [ZipArchive.Entry] = []
        var total = 0
        for (path, url) in files {
            guard let data = try? Data(contentsOf: url) else { continue }
            if data.count > Self.maxFileBytes { continue }
            total += data.count
            if total > Self.maxTotalBytes { break }
            archiveEntries.append(ZipArchive.Entry(path: path, data: data))
        }
        guard !archiveEntries.isEmpty else { throw BackupError.nothingToBackUp }

        let manifest: [String: Any] = [
            "schemaVersion": Self.schemaVersion,
            "appVersionName": appVersion,
            "createdAt": Int64(now.timeIntervalSince1970 * 1000),
            "fileCount": archiveEntries.count,
            "includesAccounts": includeAccounts,
            "auto": auto,
        ]
        let manifestData = (try? JSONSerialization.data(withJSONObject: manifest)) ?? Data("{}".utf8)
        archiveEntries.insert(ZipArchive.Entry(path: "manifest.json", data: manifestData), at: 0)

        let archive = ZipArchive.write(archiveEntries, date: now)
        try? FileManager.default.createDirectory(
            at: backupsDirectory, withIntermediateDirectories: true
        )
        let name = "\(auto ? "auto" : "backup")-\(Self.stamp(now)).zip"
        let url = backupsDirectory.appendingPathComponent(name)
        try archive.write(to: url, options: .atomic)

        pruneUnlocked(keep: Self.keepCount)
        return url
    }

    // MARK: - 恢复

    /// 恢复前会先给当前数据留一份自动备份，恢复错了还能退回来。
    @discardableResult
    func restore(_ url: URL, now: Date = Date()) throws -> Outcome {
        guard let data = try? Data(contentsOf: url) else {
            throw BackupError.io("读不到备份文件")
        }
        let entries = try ZipArchive.read(data)

        guard let manifestEntry = entries.first(where: { $0.path == "manifest.json" }),
              let manifest = (try? JSONSerialization.jsonObject(with: manifestEntry.data))
                as? [String: Any] else {
            throw BackupError.manifestMissing
        }
        let schema = int(manifest["schemaVersion"]) ?? 0
        if schema > Self.schemaVersion {
            throw BackupError.schemaTooNew(schema)
        }

        // 安全网：先把现在的内容备份一份
        _ = try? create(auto: true, includeAccounts: true, now: now)

        // manifest.json 只用于校验 schema，不落进容器：
        // 它描述的是「这个备份包」，不是应用数据；下次 create 会重新生成。
        for entry in entries where entry.path != "manifest.json" {
            let target = try safeURL(for: entry.path)
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            do {
                try entry.data.write(to: target, options: .atomic)
            } catch {
                throw BackupError.io("写入 \(entry.path) 失败：\(error.localizedDescription)")
            }
        }

        let count = entries.count - 1
        return Outcome(
            ok: true,
            message: "已恢复 \(count) 个文件；当前数据已先自动备份一份",
            needRestart: true
        )
    }

    // MARK: - 自动备份

    func loadMeta() -> Meta {
        metaLock.lock()
        defer { metaLock.unlock() }
        return JsonFileStore.read(Meta.self, from: metaFile) ?? Meta()
    }

    func updateMeta(_ transform: (inout Meta) -> Void) {
        metaLock.lock()
        defer { metaLock.unlock() }
        var meta = JsonFileStore.read(Meta.self, from: metaFile) ?? Meta()
        transform(&meta)
        JsonFileStore.write(meta, to: metaFile)
    }

    func setAutoEnabled(_ enabled: Bool) {
        updateMeta { $0.autoEnabled = enabled }
    }

    var autoEnabled: Bool { loadMeta().autoEnabled }

    /// 距上次自动备份超过 `interval` 才真正执行，返回新备份的地址（没做则 nil）。
    ///
    /// iOS 没有后台定时任务，所以这个检查挂在「App 回到前台」时。
    @discardableResult
    func autoBackupIfNeeded(
        now: Date = Date(), interval: TimeInterval = 24 * 60 * 60
    ) -> URL? {
        let meta = loadMeta()
        guard meta.autoEnabled else { return nil }

        if meta.lastAutoAt > 0 {
            let last = Date(timeIntervalSince1970: Double(meta.lastAutoAt) / 1000)
            if now.timeIntervalSince(last) < interval { return nil }
        }

        guard let url = try? create(auto: true, includeAccounts: true, now: now) else {
            return nil
        }
        updateMeta { $0.lastAutoAt = Int64(now.timeIntervalSince1970 * 1000) }
        return url
    }

    // MARK: - 删除 / 清理

    @discardableResult
    func delete(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }

    func prune(keep: Int = keepCount) {
        lock.lock()
        defer { lock.unlock() }
        pruneUnlocked(keep: keep)
    }

    private func pruneUnlocked(keep: Int) {
        let entries = listUnlocked()
        guard entries.count > keep else { return }
        for entry in entries.dropFirst(keep) {
            try? FileManager.default.removeItem(at: entry.url)
        }
    }

    // MARK: - 内部

    /// 收集要备份的文件（相对路径 → URL）。跳过备份目录本身与临时文件。
    private func collectFiles(includeAccounts: Bool) -> [(String, URL)] {
        let excludedDirectories: Set<String> = ["backups"]
        /// 含账号与加密密码的文件
        let accountFiles: Set<String> = ["settings.json", "power.json"]

        var result: [(String, URL)] = []
        let base = container.standardizedFileURL
        guard let enumerator = FileManager.default.enumerator(
            at: base,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        for case let url as URL in enumerator {
            let relative = url.standardizedFileURL.path
                .replacingOccurrences(of: base.path, with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !relative.isEmpty else { continue }

            let topLevel = relative.split(separator: "/").first.map(String.init) ?? relative
            if excludedDirectories.contains(topLevel) {
                enumerator.skipDescendants()
                continue
            }
            if url.pathExtension.lowercased() == "tmp" { continue }
            if !includeAccounts && accountFiles.contains(relative) { continue }

            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            if let size = values?.fileSize, size > Self.maxFileBytes { continue }
            result.append((relative, url))
        }
        return result.sorted { $0.0 < $1.0 }
    }

    /// 把备份里的相对路径解析成容器内的绝对路径，拒绝越界与绝对路径。
    private func safeURL(for relativePath: String) throws -> URL {
        guard !relativePath.hasPrefix("/"), !relativePath.contains("..") else {
            throw BackupError.unsafePath(relativePath)
        }
        guard !relativePath.isEmpty else { throw BackupError.unsafePath(relativePath) }
        let target = container.appendingPathComponent(relativePath).standardizedFileURL
        let base = container.standardizedFileURL
        guard target.path.hasPrefix(base.path + "/") else {
            throw BackupError.unsafePath(relativePath)
        }
        return target
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    private func int(_ any: Any?) -> Int? {
        if let value = any as? Int { return value }
        if let number = any as? NSNumber { return number.intValue }
        return nil
    }

    private func int64(_ any: Any?) -> Int64? {
        if let value = any as? Int64 { return value }
        if let number = any as? NSNumber { return number.int64Value }
        return nil
    }
}
