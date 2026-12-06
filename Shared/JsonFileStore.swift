import Foundation

// MARK: - 本地存储基建
//
// 原项目不用数据库：全部是「JSON 文件 + DataStore Preferences」。
// iOS 侧保持同样形态，1:1 对应，避免引入 SwiftData 带来的迁移风险。

enum AppPaths {
    /// App Group 标识。Widget / 通知扩展要和主 App 共享数据时必须一致。
    /// 首次配置签名时在 Apple Developer 后台创建，并写进 entitlements。
    static let appGroupID = "group.com.schedr.app"

    /// 主数据目录：优先 App Group 容器（这样小组件能读到），退回 Application Support。
    static var container: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SchedR", isDirectory: true)
    }

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// 图片笔记的落盘目录
    static var noteImages: URL {
        container.appendingPathComponent("notes", isDirectory: true)
    }

    /// Python 侧 cookie 落盘目录（对应 Android 的 filesDir）
    static var pythonCookies: URL {
        container.appendingPathComponent("python-cookies", isDirectory: true)
    }

    @discardableResult
    static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum JsonFileStore {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        // 与原项目 kotlinx.serialization 的默认行为对齐：不排序 key、不格式化，
        // 便于和 Android 侧缓存做逐字节比对排查问题。
        e.outputFormatting = []
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        return d
    }()

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    /// 原子写：`.atomic` 会先写临时文件再 rename，断电不会留下半个 JSON。
    @discardableResult
    static func write<T: Encodable>(_ value: T, to url: URL) -> Bool {
        do {
            AppPaths.ensure(url.deletingLastPathComponent())
            let data = try encoder.encode(value)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// - Returns: 文件不存在也算成功（目标状态已达成）。
    @discardableResult
    static func remove(_ url: URL) -> Bool {
        if !FileManager.default.fileExists(atPath: url.path) { return true }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }
}
