import Foundation

/// 四六级考试倒计时。
///
/// 日期来源分两层（与上游 `CetCountdown.kt` 一致）：
///
/// 1. **已知考期表** —— 优先级最高。上游作者确认 2026 年 12 月这场是 **12 月 12 日（周六）**，
///    这与「当月第 3 个周六」的通用规则不同，说明官方确实会调整，
///    所以已知场次必须用确切日期，不能靠规则推。
/// 2. 超出已知表范围时，退回通用规则（6 月 / 12 月的第 3 个周六）兜底，
///    保证 App 不会因为跨年而永远显示「已结束」。
///
/// ⚠️ 已知表里**只有两个日期**，都来自上游代码，不是我编的：
///   · 2026-12-12 —— 上游注释写明「主人确认」
///   · 2027-06-19 —— 上游注释写明「按规则推算，待官方公告后校正」
/// 官方公告新日期后，改 `knownDates` 即可，不要在这里加猜测值。
enum CetCountdown {

    /// 已知考期（升序）。来源见类型注释。
    static let knownDates: [(year: Int, month: Int, day: Int)] = [
        (2026, 12, 12),
        (2027, 6, 19),
    ]

    struct Result: Equatable {
        /// 目标考试日（当天 00:00）
        var date: Date
        /// 距离考试还有几天；当天为 0
        var days: Int
        /// 主行：今天考试 / 明天考试 / N / 已结束
        var headline: String
        /// 副行：日期与鼓励语
        var subtitle: String
        /// 是否落在已知考期上（false 表示是规则推算的，界面上可以标注「待官方确认」）
        var isConfirmed: Bool
    }

    // MARK: - 计算

    static func compute(
        today: Date = Date(),
        override: Date? = nil,
        calendar: Calendar = .current
    ) -> Result {
        let day = calendar.startOfDay(for: today)
        let (target, confirmed) = nextExamDate(today: day, override: override, calendar: calendar)
        let days = daysBetween(day, target, calendar: calendar)

        return Result(
            date: target,
            days: days,
            headline: headline(days: days),
            subtitle: subtitle(days: days, target: target, calendar: calendar),
            isConfirmed: confirmed
        )
    }

    /// 下一次考试日。`override` 是用户在设置里手填的日期（优先级最高）。
    static func nextExamDate(
        today: Date,
        override: Date? = nil,
        calendar: Calendar = .current
    ) -> (date: Date, confirmed: Bool) {
        let day = calendar.startOfDay(for: today)

        if let override {
            let overridden = calendar.startOfDay(for: override)
            if overridden >= day { return (overridden, true) }
        }

        // 1) 已知表：取今天及之后最近的一场
        for item in knownDates {
            if let date = date(year: item.year, month: item.month, day: item.day, calendar: calendar),
               date >= day {
                return (date, true)
            }
        }

        // 2) 已知表用完 → 按通用规则推算后续场次
        let lastKnownYear = knownDates.last?.year ?? calendar.component(.year, from: day)
        var candidates: [Date] = []
        for year in lastKnownYear...(lastKnownYear + 2) {
            if let june = thirdSaturday(year: year, month: 6, calendar: calendar) {
                candidates.append(june)
            }
            if let december = thirdSaturday(year: year, month: 12, calendar: calendar) {
                candidates.append(december)
            }
        }
        candidates.sort()

        if let next = candidates.first(where: { $0 >= day }) {
            // 规则推算的日期：官方随时可能调整，界面要能区分
            return (next, isKnown(next, calendar: calendar))
        }
        return (candidates.last ?? day, false)
    }

    /// 某月第三个周六（CET 的通用规律）
    static func thirdSaturday(
        year: Int, month: Int, calendar: Calendar = .current
    ) -> Date? {
        guard let first = date(year: year, month: month, day: 1, calendar: calendar) else {
            return nil
        }
        // Calendar 的 weekday：1=周日 … 7=周六
        let weekday = calendar.component(.weekday, from: first)
        let offsetToSaturday = (7 - weekday + 7) % 7        // 距本月第一个周六还有几天
        return calendar.date(byAdding: .day, value: offsetToSaturday + 14, to: first)
    }

    static func daysBetween(_ from: Date, _ to: Date, calendar: Calendar = .current) -> Int {
        let a = calendar.startOfDay(for: from)
        let b = calendar.startOfDay(for: to)
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    // MARK: - 文案

    static func headline(days: Int) -> String {
        switch days {
        case 0: return "今天考试"
        case 1: return "明天考试"
        case let n where n > 0: return "\(n)"
        default: return "已结束"
        }
    }

    /// 副行刻意不再写「天后」：主行已经是「20 天」，否则会读成「20 天 天后」
    static func subtitle(days: Int, target: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day], from: target)
        let month = parts.month ?? 0
        let dayOfMonth = parts.day ?? 0
        switch days {
        case 0: return "\(month) 月 \(dayOfMonth) 日 · 加油"
        case 1: return "\(month) 月 \(dayOfMonth) 日 · 稳住"
        case let n where n > 0: return "考六级 · \(month) 月 \(dayOfMonth) 日"
        default: return ""
        }
    }

    // MARK: - 工具

    private static func date(
        year: Int, month: Int, day: Int, calendar: Calendar
    ) -> Date? {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        guard let parsed = calendar.date(from: components) else { return nil }
        // 归一化校验：2 月 30 日这类非法输入会被 Calendar 自动滚动
        let check = calendar.dateComponents([.year, .month, .day], from: parsed)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return calendar.startOfDay(for: parsed)
    }

    private static func isKnown(_ date: Date, calendar: Calendar) -> Bool {
        for item in knownDates {
            if let known = self.date(year: item.year, month: item.month, day: item.day,
                                     calendar: calendar),
               calendar.isDate(known, inSameDayAs: date) {
                return true
            }
        }
        return false
    }
}
