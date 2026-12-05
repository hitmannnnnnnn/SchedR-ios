import Foundation

/// 新手引导进度。
///
/// 规则：老用户（initialized）直接沿用已存的 completed/step；
/// 新用户如果已经有存档（hasExistingProfile，比如重装了但没清数据），
/// 视为已完成引导，避免再走一遍。
struct WelcomeProgress: Equatable {
    static let lastStep = 4

    var completed: Bool
    var step: Int

    static func resolve(
        initialized: Bool, completed: Bool, step: Int, hasExistingProfile: Bool
    ) -> WelcomeProgress {
        if initialized {
            return WelcomeProgress(completed: completed, step: min(max(step, 0), lastStep))
        }
        return WelcomeProgress(
            completed: hasExistingProfile,
            step: hasExistingProfile ? lastStep : 0
        )
    }
}

/// 设置持久化。
///
/// 与 Android 的差异（有意为之，已记录在 docs/PORTING-NOTES.md）：
/// Android 用 DataStore 逐 key 存，这里把整个 `AppSettings` 存成一个 JSON 文件。
///  · 好处：53 个字段不用写 53 对 getter/setter，漏字段的 bug 直接消失；
///  · 代价：单次写入是整体覆盖 —— 用原子写兜底，不会出现半个文件；
///  · 语义保持一致：读取后统一做一次 normalize（默认值 + 夹取范围），
///    和 Android 在 `flow.map {}` 里做的夹取完全对应。
final class SettingsStore {
    private let file: URL
    private let lock = NSLock()
    private var cached: AppSettings?

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("settings.json")
    }

    /// 当前设置（首次访问读文件，之后走内存）。
    var current: AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return currentLocked()
    }

    func save(_ settings: AppSettings) {
        lock.lock()
        defer { lock.unlock() }
        let normalized = Self.normalize(settings)
        cached = normalized
        JsonFileStore.write(normalized, to: file)
    }

    /// 按需修改并存盘。
    @discardableResult
    func update(_ transform: (inout AppSettings) -> Void) -> AppSettings {
        lock.lock()
        var settings = currentLocked()
        transform(&settings)
        let normalized = Self.normalize(settings)
        cached = normalized
        JsonFileStore.write(normalized, to: file)
        lock.unlock()
        return normalized
    }

    /// 丢弃内存缓存，下次访问重新读盘（备份恢复后用）。
    func reload() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    func reset() {
        lock.lock()
        cached = AppSettings()
        JsonFileStore.remove(file)
        lock.unlock()
    }

    // MARK: - 内部

    private func currentLocked() -> AppSettings {
        if let cached { return cached }
        let loaded = JsonFileStore.read(AppSettings.self, from: file) ?? AppSettings()
        let normalized = Self.normalize(loaded)
        cached = normalized
        return normalized
    }

    /// 对应 Android `flow.map {}` 里的默认值 / 夹取逻辑。
    static func normalize(_ s: AppSettings) -> AppSettings {
        var out = s

        // baseUrl 为空时回落默认入口（Android：takeIf { it.isNotBlank() } ?: DEFAULT）
        let trimmedBase = out.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBase.isEmpty {
            out.baseUrl = SchedRDefaults.defaultBaseURL
        } else {
            out.baseUrl = trimmedBase
        }

        // welcomeStep 夹到 0...4
        out.welcomeStep = min(max(out.welcomeStep, 0), WelcomeProgress.lastStep)

        // termWeeks 夹到 4...30
        out.termWeeks = min(max(out.termWeeks, 4), 30)

        // holidayHidden：去空白、丢空串（Android 是把逗号串 split + trim + filter）
        out.holidayHidden = out.holidayHidden
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return out
    }
}
