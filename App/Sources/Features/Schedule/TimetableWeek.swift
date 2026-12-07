import CoreGraphics
import Foundation

/// 课表表头日期条上的一天。
///
/// 参考 XDYOU（traintime_pda）的日程表：表头不是只写「一二三四五」，
/// 而是「周几 + 具体日号」，今天用实心圆包住 —— 这样一眼就知道
/// 现在看的是哪一周的哪一天，不用再回顶部数格子。
struct TimetableDay: Identifiable, Equatable {
    /// 1=周一 … 7=周日
    let day: Int
    /// 「一」「二」…（今天显示「今天」）
    let weekdayText: String
    /// 日号，如「7」
    let dateText: String
    let isToday: Bool

    var id: Int { day }
}

/// 周次 ↔ 日期换算（纯函数，可测试）。
///
/// 需要它是因为网格上的列是「周一…周日」，而用户点的是「第 N 周」，
/// 两者之间少了一次「第 N 周周一到底是几号」的换算。
enum WeekDates {

    /// 第 1 周周一的 epoch day。
    ///
    /// 学期起始日本身不一定落在周一（用户可以手填任意一天），
    /// 所以先按起始日的星期回退到那一周的周一，保证列与星期对齐。
    static func firstMonday(termStartEpochDay: Int64, calendar: Calendar = .current) -> Int64? {
        guard termStartEpochDay > 0 else { return nil }
        let start = EpochDay.date(from: termStartEpochDay, calendar: calendar)
        let weekday = WeekdayIndex.mondayBased(from: start, calendar: calendar)
        guard let monday = calendar.date(byAdding: .day, value: -(weekday - 1), to: start) else {
            return nil
        }
        return EpochDay.day(from: monday, calendar: calendar)
    }

    /// 某周从周一起的若干天。
    /// - Parameter count: 5（隐藏周末）或 7
    static func days(
        week: Int,
        termStartEpochDay: Int64,
        count: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [TimetableDay] {
        guard let monday = firstMonday(termStartEpochDay: termStartEpochDay, calendar: calendar),
              count > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        let base = monday + Int64(max(week, 1) - 1) * 7
        return (1...count).map { day in
            let epoch = base + Int64(day - 1)
            let date = EpochDay.date(from: epoch, calendar: calendar)
            let isToday = calendar.startOfDay(for: date) == today
            return TimetableDay(
                day: day,
                weekdayText: isToday ? "今天" : WeekDates.weekdaySymbol(day),
                dateText: "\(calendar.component(.day, from: date))",
                isToday: isToday
            )
        }
    }

    /// 表头左上角的月份标签（该周周一的月份）。
    static func monthText(
        week: Int,
        termStartEpochDay: Int64,
        calendar: Calendar = .current
    ) -> String? {
        guard let monday = firstMonday(termStartEpochDay: termStartEpochDay, calendar: calendar) else {
            return nil
        }
        let epoch = monday + Int64(max(week, 1) - 1) * 7
        let date = EpochDay.date(from: epoch, calendar: calendar)
        return "\(calendar.component(.month, from: date))月"
    }

    /// 「一」「二」…（列宽只有 40 多点的窄表头，不带「周」字）
    static func weekdaySymbol(_ day: Int) -> String {
        guard (1...7).contains(day) else { return "?" }
        return String(WeekdayIndex.names[day - 1].suffix(1))
    }
}

/// 顶部周条的一格。
struct TimetableWeekChip: Identifiable, Equatable {
    let week: Int
    /// 这一周有课的星期集合（1=周一 … 7=周日）
    let busyDays: Set<Int>
    /// 是不是「当前周」
    let isCurrent: Bool

    var id: Int { week }
}

enum WeekStrip {

    static func busyDays(_ courses: [CourseBlock]) -> Set<Int> {
        Set(courses.map(\.dayOfWeek).filter { (1...7).contains($0) })
    }

    /// 周条数据。
    /// - Parameter coursesByWeek: 第 N 周 → 该周显示的课（已按周过滤）
    static func build(
        coursesByWeek: [Int: [CourseBlock]],
        weekCount: Int,
        currentWeek: Int
    ) -> [TimetableWeekChip] {
        guard weekCount > 0 else { return [] }
        return (1...weekCount).map { week in
            TimetableWeekChip(
                week: week,
                busyDays: busyDays(coursesByWeek[week] ?? []),
                isCurrent: week == currentWeek
            )
        }
    }
}

/// 「现在」在网格里的位置。
///
/// 节次时间不是等分的（课间有空隙），所以不能按「当前分钟 / 一天」线性映射，
/// 而是逐节判断：落在某节之内按该节的起止插值，落在课间就停在两节的分界线上。
enum TimetableNow {

    /// "08:20" → 500
    static func minutes(of text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// 当前时刻相对网格顶部的 y。不在任何一节的时间范围内时返回 nil。
    static func y(
        now: Date,
        periodTimes: [PeriodTime],
        rows: Int,
        cellHeight: CGFloat,
        calendar: Calendar = .current
    ) -> CGFloat? {
        let times = periodTimes
            .filter { (1...max(rows, 1)).contains($0.period) }
            .sorted { $0.period < $1.period }
        guard let first = times.first, let last = times.last,
              let firstStart = minutes(of: first.startText),
              let lastEnd = minutes(of: last.endText) else { return nil }

        let t = minutes(of: now, calendar: calendar)
        guard t >= firstStart, t <= lastEnd else { return nil }

        for (index, time) in times.enumerated() {
            guard let start = minutes(of: time.startText),
                  let end = minutes(of: time.endText) else { continue }
            let top = CGFloat(time.period - 1) * cellHeight
            if t >= start, t <= end {
                let span = max(end - start, 1)
                let fraction = CGFloat(t - start) / CGFloat(span)
                return top + fraction * cellHeight
            }
            // 课间：贴在两节之间的分界线上
            if t > end, index + 1 < times.count,
               let nextStart = minutes(of: times[index + 1].startText), t < nextStart {
                return top + cellHeight
            }
        }
        return nil
    }

    /// 这门课今天是不是已经上完了（只对「今天」那一列有意义）。
    /// 上完的课压暗一点，视线自然落在还没上的课上。
    static func hasEnded(
        _ course: CourseBlock,
        now: Date,
        periodTimes: [PeriodTime],
        calendar: Calendar = .current
    ) -> Bool {
        guard WeekdayIndex.mondayBased(from: now, calendar: calendar) == course.dayOfWeek else {
            return false
        }
        guard let time = periodTimes.first(where: { $0.period == course.endPeriod }),
              let end = minutes(of: time.endText) else { return false }
        return minutes(of: now, calendar: calendar) > end
    }
}
