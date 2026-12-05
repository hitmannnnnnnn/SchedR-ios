import Foundation

/// 从 App 包内读取考研数据并构建目录。
///
/// 两个 JSON 加起来 350 KB，全量解析几十毫秒，所以只在首次访问时读，
/// 结果缓存在内存；对外暴露同步接口，调用方自己放到后台队列。
final class KaoyanRepository {
    static let shared = KaoyanRepository()

    private let lock = NSLock()
    private var cached: KaoyanCatalog?

    private init() {}

    var catalog: KaoyanCatalog {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let loaded = Self.load()
        cached = loaded
        return loaded
    }

    /// 是否成功读到数据。读不到时界面要能明确提示，而不是显示空列表。
    var isAvailable: Bool {
        !catalog.offerings.isEmpty || !catalog.schools.isEmpty
    }

    // MARK: - 解析（internal 供测试）

    static func load(bundle: Bundle = .main) -> KaoyanCatalog {
        var catalog = KaoyanCatalog()

        if let data = readData(named: "units", bundle: bundle) {
            catalog.schools = parseSchools(data)
        }
        if let data = readData(named: "offerings", bundle: bundle) {
            catalog.offerings = parseOfferings(data)
        }
        return catalog
    }

    static func parseSchools(_ data: Data) -> [KaoyanSchool] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return []
        }
        var result: [KaoyanSchool] = []
        result.reserveCapacity(array.count)

        for case let object as [String: Any] in array {
            let name = string(object["n"])
            if name.isEmpty { continue }
            result.append(
                KaoyanSchool(
                    name: name,
                    region: string(object["r"]),
                    department: string(object["d"]),
                    doubleFirstClass: flag(object["f"]),
                    selfMarking: flag(object["z"]),
                    hasGraduateSchool: flag(object["g"])
                )
            )
        }
        return result
    }

    static func parseOfferings(_ data: Data) -> [KaoyanOffering] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return []
        }
        var result: [KaoyanOffering] = []
        result.reserveCapacity(array.count)

        for case let object as [String: Any] in array {
            let school = string(object["s"])
            if school.isEmpty { continue }
            result.append(
                KaoyanOffering(
                    school: school,
                    college: string(object["c"]),
                    majorCode: string(object["mc"]),
                    majorName: string(object["m"]),
                    degreeType: string(object["d"]),
                    region: string(object["r"]),
                    enrollment: string(object["e"]),
                    planned: string(object["p"])
                )
            )
        }
        return result
    }

    // MARK: - 私有

    private static func readData(named name: String, bundle: Bundle) -> Data? {
        // kaoyan 目录是 folder 引用，在包里保持原层级
        if let url = bundle.resourceURL?
            .appendingPathComponent("kaoyan", isDirectory: true)
            .appendingPathComponent("\(name).json"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        // 兼容被打平的情况（万一 folder 引用失效）
        if let url = bundle.url(forResource: name, withExtension: "json") {
            return try? Data(contentsOf: url)
        }
        return nil
    }

    private static func string(_ any: Any?) -> String {
        if let text = any as? String { return text }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    /// 数据源里布尔值是 "1" / "0" 字符串
    private static func flag(_ any: Any?) -> Bool {
        string(any) == "1"
    }
}
