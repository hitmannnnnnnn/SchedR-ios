import Foundation

// MARK: - 与 Kotlin `data/TermCalculator.kt` 一一对应

/// 学年 + 学期序号。
/// xnm：如 2025 表示 2025-2026 学年；term：1 / 2 / 3。
struct TermSpec: Codable, Hashable, Comparable {
    var xnm: Int
    var term: Int

    /// 学期先后顺序，与「学期结束的日历年」无关。
    var rank: Int { xnm * 3 + term }

    var label: String { "\(xnm)-\(xnm + 1)学年 第\(term)学期" }

    static func < (lhs: TermSpec, rhs: TermSpec) -> Bool { lhs.rank < rhs.rank }
}

enum TermCalculator {
    /// 按校历规则推断「当前」学期：
    /// 9 月起秋季学期（当年学年第 1 学期，如 2026-09-01 → 2026-2027 学年第 1 学期）；
    /// 3 月起春季学期（上学年第 2 学期，如 2027-03-05 → 2026-2027 学年第 2 学期）；
    /// 1 月–2 月（寒假 / 秋季学期考试周）归上学年秋季学期。
    static func autoTerm(for date: Date = Date(), calendar: Calendar = .current) -> TermSpec {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let year = comps.year ?? 2000
        let month = comps.month ?? 1
        if month >= 9 { return TermSpec(xnm: year, term: 1) }
        if month >= 3 { return TermSpec(xnm: year - 1, term: 2) }
        return TermSpec(xnm: year - 1, term: 1)
    }

    /// 学期起始日默认推算：第 1 学期 = 8 月末的第一个周一；
    /// 第 2 学期 = 2 月末的第一个周一；第 3 学期（短学期）= 6 月 1 日当周周一。
    static func defaultTermStart(
        xnm: Int, term: Int, calendar: Calendar = .current
    ) -> Date {
        var comps = DateComponents()
        switch term {
        case 2:
            comps.year = xnm + 1
            comps.month = 2
            comps.day = 23
        case 3:
            comps.year = xnm + 1
            comps.month = 6
            comps.day = 1
        default:
            comps.year = xnm
            comps.month = 8
            comps.day = 26
        }
        let anchor = calendar.date(from: comps) ?? Date()
        return nextOrSameMonday(from: anchor, calendar: calendar)
    }

    /// 今天处于第几周（未开学时返回 1）。
    static func weekOf(
        termStart: Date, today: Date = Date(), calendar: Calendar = .current
    ) -> Int {
        let from = calendar.startOfDay(for: termStart)
        let to = calendar.startOfDay(for: today)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        if days < 0 { return 1 }
        return days / 7 + 1
    }

    static func weekStart(
        termStart: Date, week: Int, calendar: Calendar = .current
    ) -> Date {
        let days = max(week - 1, 0) * 7
        return calendar.date(byAdding: .day, value: days, to: termStart) ?? termStart
    }

    static func shouldReplaceLatest(existing: TermSpec?, incoming: TermSpec) -> Bool {
        guard let existing else { return true }
        return incoming.rank >= existing.rank
    }

    static func automaticTarget(cal: TermSpec, cached: TermSpec?) -> TermSpec {
        if let cached, cached.rank > cal.rank { return cached }
        return cal
    }

    /// 学年学期下拉可选项：以中心学期为准，前后各推一年。
    static func selectableTerms(center: TermSpec) -> [TermSpec] {
        var out: [TermSpec] = []
        for xnm in (center.xnm - 1)...(center.xnm + 1) {
            out.append(TermSpec(xnm: xnm, term: 1))
            out.append(TermSpec(xnm: xnm, term: 2))
        }
        return out
    }

    /// Calendar 的 weekday：1 = 周日，2 = 周一 …… 7 = 周六。
    private static func nextOrSameMonday(from date: Date, calendar: Calendar) -> Date {
        let weekday = calendar.component(.weekday, from: date)
        let delta = (2 - weekday + 7) % 7
        return calendar.date(byAdding: .day, value: delta, to: date) ?? date
    }
}
