import Foundation

/// 一条电表读数。
///
/// 上游（`PowerHistoryStore.kt`）同一个思路：学校接口只给「此刻余额」，
/// 没有按天的账单，所以每次刷新在这里记一条，趋势只能由相邻读数相减推出来。
struct PowerPoint: Codable, Equatable {
    /// 记录时间（毫秒）
    var at: Int64
    /// 读数。照明表是剩余电量（度），空调表是余额（元）——单位由设备决定，
    /// 所以下面所有计算都只做「相邻两点相减」，不假设单位。
    var kwh: Double
    /// 设备号。换了绑定就换一份历史，避免两户的曲线拼在一起。
    var deviceCode: String
}

/// 某一天的用电量。
struct DailyUsage: Equatable, Identifiable {
    /// 当天 0 点的毫秒时间戳
    var dayStart: Int64
    var kwh: Double
    /// 这一天由几段读数推算而来（段数越多越可信）
    var samples: Int
    var id: Int64 { dayStart }
}

/// 读数 → 每日用电 → 平均值 的纯逻辑。
///
/// 全部函数无副作用、不碰磁盘，测试里用构造的读数即可覆盖。
enum PowerTrend {
    /// 保留天数，与上游 `KEEP_MS = 30 天` 一致
    static let retentionDays = 30

    /// 低于这个差值就当「没变化」，避免浮点噪声造出假的用电日
    static let epsilon = 0.001

    // MARK: - 解析

    /// 把接口里的读数文本转成数字。
    ///
    /// 实际见过：`137.78`、`137.78度`、`41.2`、`—`（无数据）。
    /// 遇到 `—` 之类拿不到数字的一律返回 nil，宁可少一个点也不写 0。
    static func parseReading(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var buffer = ""
        var sawDigit = false
        var sawDot = false
        for character in trimmed {
            if character.isNumber {
                buffer.append(character)
                sawDigit = true
            } else if character == ".", sawDigit, !sawDot {
                buffer.append(character)
                sawDot = true
            } else if sawDigit {
                break
            }
        }
        guard sawDigit, let value = Double(buffer) else { return nil }
        return value
    }

    // MARK: - 记录

    /// 落一条新读数，返回新的历史数组。
    ///
    /// 规则（与上游一致 + 一点收敛）：
    /// - 同一天只留最后一条（一天刷十次不留十个点，否则曲线全挤在一天）
    /// - 只保留最近 `retentionDays` 天
    /// - 按时间升序返回
    static func record(
        _ existing: [PowerPoint],
        kwh: Double,
        at: Int64,
        deviceCode: String,
        calendar: Calendar = .current
    ) -> [PowerPoint] {
        guard at > 0, kwh.isFinite, !deviceCode.isEmpty else { return existing }
        let day = calendar.startOfDay(for: date(at))
        var list = existing.filter { !($0.deviceCode == deviceCode && calendar.isDate(date($0.at), inSameDayAs: day)) }
        list.append(PowerPoint(at: at, kwh: kwh, deviceCode: deviceCode))
        let floor = calendar.date(byAdding: .day, value: -retentionDays, to: day) ?? day
        let floorMillis = millis(floor)
        return list
            .filter { $0.at >= floorMillis }
            .sorted { $0.at < $1.at }
    }

    // MARK: - 每日用电

    /// 由相邻读数相减得到每日用电量。
    ///
    /// - 差值为正：这户在这段时间里用了这么多，按自然日天数平均分摊到每一天
    /// - 差值为负或接近 0：充值/换表/没变化，直接跳过（不计入用电）
    /// - 只有一天内的两条读数：整天算一次，`days = 1`
    static func daily(
        _ points: [PowerPoint],
        deviceCode: String,
        calendar: Calendar = .current
    ) -> [DailyUsage] {
        let list = points
            .filter { deviceCode.isEmpty || $0.deviceCode == deviceCode }
            .sorted { $0.at < $1.at }
        guard list.count >= 2 else { return [] }

        var buckets: [Int64: (kwh: Double, samples: Int)] = [:]
        for index in 1..<list.count {
            let previous = list[index - 1]
            let current = list[index]
            let delta = previous.kwh - current.kwh
            guard delta > epsilon else { continue }

            let startPrevious = calendar.startOfDay(for: date(previous.at))
            let startCurrent = calendar.startOfDay(for: date(current.at))
            let span = calendar.dateComponents([.day], from: startPrevious, to: startCurrent).day ?? 0
            let days = max(span, 1)
            let perDay = delta / Double(days)

            for back in 0..<days {
                guard let day = calendar.date(byAdding: .day, value: -back, to: startCurrent) else { continue }
                let key = millis(day)
                let currentBucket = buckets[key] ?? (0, 0)
                buckets[key] = (currentBucket.kwh + perDay, currentBucket.samples + 1)
            }
        }

        return buckets
            .map { DailyUsage(dayStart: $0.key, kwh: $0.value.kwh, samples: $0.value.samples) }
            .sorted { $0.dayStart < $1.dayStart }
    }

    /// 最近 `days` 天的日均用电；没有可用数据返回 nil。
    static func averageDaily(_ daily: [DailyUsage], days: Int = 7) -> Double? {
        let tail = daily.suffix(days).filter { $0.kwh > epsilon }
        guard !tail.isEmpty else { return nil }
        return tail.reduce(0) { $0 + $1.kwh } / Double(tail.count)
    }

    /// 区间内总用电
    static func total(_ daily: [DailyUsage]) -> Double {
        daily.reduce(0) { $0 + $1.kwh }
    }

    /// 按当前日均估算还能用几天；数据不足返回 nil（不猜）。
    static func daysLeft(battery: Double, average: Double?) -> Double? {
        guard let average, average > 0.01, battery.isFinite, battery > 0 else { return nil }
        return battery / average
    }

    /// 充值发生的日子（余额往上跳）。用来在趋势里标一下，避免把充值当用电。
    static func rechargeDays(
        _ points: [PowerPoint],
        deviceCode: String,
        calendar: Calendar = .current
    ) -> [Int64] {
        let list = points
            .filter { deviceCode.isEmpty || $0.deviceCode == deviceCode }
            .sorted { $0.at < $1.at }
        guard list.count >= 2 else { return [] }
        var days: Set<Int64> = []
        for index in 1..<list.count {
            if list[index].kwh - list[index - 1].kwh > epsilon {
                days.insert(millis(calendar.startOfDay(for: date(list[index].at))))
            }
        }
        return days.sorted()
    }

    /// 最近一天有数据的用电量
    static func latestDaily(_ daily: [DailyUsage]) -> DailyUsage? {
        daily.last
    }

    // MARK: - 格式化

    static func kwhText(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    static func daysText(_ value: Double) -> String {
        if value >= 10 { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }

    // MARK: - 私有

    private static func date(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    private static func millis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

/// 读数历史的本地存储（独立 JSON，和 `power.json` 分开）。
final class PowerHistoryStore {
    private let file: URL
    private let lock = NSLock()

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("power-history.json")
    }

    func load() -> [PowerPoint] {
        lock.lock()
        defer { lock.unlock() }
        return JsonFileStore.read([PowerPoint].self, from: file) ?? []
    }

    @discardableResult
    func append(kwh: Double, at: Int64, deviceCode: String, calendar: Calendar = .current) -> [PowerPoint] {
        lock.lock()
        defer { lock.unlock() }
        let existing = JsonFileStore.read([PowerPoint].self, from: file) ?? []
        let updated = PowerTrend.record(
            existing, kwh: kwh, at: at, deviceCode: deviceCode, calendar: calendar
        )
        JsonFileStore.write(updated, to: file)
        return updated
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.remove(file)
    }

    /// 只用于测试：直接读文件路径
    var fileURL: URL { file }
}
