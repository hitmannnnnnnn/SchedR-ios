import Foundation

/// 一天节假日。
/// - date: yyyy-MM-dd
/// - name: 节日名；调休那天的名字是「春节前补班」这类
/// - off:  true = 法定放假；false = 调休上班（周末补班）
struct HolidayDay: Codable, Hashable, Identifiable {
    var date: String
    var name: String
    var off: Bool

    var id: String { date }
}

enum HolidayError: Error, LocalizedError {
    case badResponse(Int)
    case badPayload
    case api(String)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "节假日接口 HTTP \(code)"
        case .badPayload: return "节假日接口返回无法解析"
        case .api(let msg): return msg
        }
    }
}

/// 国家法定节假日 + 调休。
///
/// 数据源用 timor.tech 的公开接口（无 key、按年返回整年安排），
/// 拉到之后按年写进 `<container>/holidays_<year>.json`，之后优先读缓存：
///   · 校园网 / 弱网时也能用上次的结果；
///   · 同一年的数据不会每次进页面都重新请求。
enum HolidayRepo {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var mem: [Int: [HolidayDay]] = [:]

    /// 只读缓存（内存 → 文件），不发网络请求。适合在视图构建时同步取一次。
    static func cached(year: Int) -> [HolidayDay]? {
        lock.lock()
        if let hit = mem[year] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let url = file(year)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let list = JsonFileStore.read([HolidayDay].self, from: url) else { return nil }

        lock.lock()
        mem[year] = list
        lock.unlock()
        return list
    }

    /// 网络优先，失败回落缓存；两样都没有就返回空表（界面自己提示）。
    static func load(year: Int, force: Bool = false) async -> [HolidayDay] {
        if !force, let hit = cached(year: year) { return hit }
        if let fresh = try? await fetch(year: year), !fresh.isEmpty {
            lock.lock()
            mem[year] = fresh
            lock.unlock()
            JsonFileStore.write(fresh, to: file(year))
            return fresh
        }
        return cached(year: year) ?? []
    }

    static func clear(year: Int) {
        lock.lock()
        mem[year] = nil
        lock.unlock()
        JsonFileStore.remove(file(year))
    }

    private static func file(_ year: Int) -> URL {
        AppPaths.container.appendingPathComponent("holidays_\(year).json")
    }

    /// 接口结构（实测 2026）：
    /// {"code":0,"holiday":{"01-01":{"holiday":true,"name":"元旦","date":"2026-01-01"},
    ///                      "01-04":{"holiday":false,"name":"元旦后补班","date":"2026-01-04"}}}
    private static func fetch(year: Int) async throws -> [HolidayDay] {
        guard let url = URL(string: "https://timor.tech/api/holiday/year/\(year)") else {
            throw HolidayError.badPayload
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw HolidayError.badResponse(http.statusCode)
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HolidayError.badPayload
        }
        let code = (root["code"] as? Int) ?? -1
        if code != 0 {
            throw HolidayError.api((root["msg"] as? String) ?? "节假日接口异常")
        }
        guard let holiday = root["holiday"] as? [String: Any] else { return [] }

        var out: [HolidayDay] = []
        out.reserveCapacity(holiday.count)
        for (key, value) in holiday {
            guard let item = value as? [String: Any] else { continue }
            let rawDate = (item["date"] as? String) ?? ""
            let date = rawDate.isEmpty ? "\(year)-\(key)" : rawDate
            out.append(
                HolidayDay(
                    date: date,
                    name: (item["name"] as? String) ?? "",
                    off: (item["holiday"] as? Bool) ?? false
                )
            )
        }
        return out.sorted { $0.date < $1.date }
    }
}
