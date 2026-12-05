import Foundation

/// 课表表头上的节假日标记。
///
/// 上游 `ScheduleGrid` 的规则（逐条对应）：
///  · `dateKey` 用 `yyyy-MM-dd`
///  · 日期在 `hiddenHolidays` 里 → 不画
///  · `off && holidayMark` → 画（法定放假，红）
///  · `!off && holidayRestMark` → 画（调休补班，琥珀）
///
/// 这里只做「算不算、画什么」，颜色由视图决定。
enum HolidayMarks {

    struct Mark: Equatable {
        var name: String
        /// true = 法定放假；false = 调休上班
        var off: Bool
    }

    /// `yyyy-MM-dd`（本地时区，与上游 `LocalDate.toString()` 口径一致）
    static func dateKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
        )
    }

    /// 某一列的日期：第 `week` 周的第 `day` 天（1=周一）。
    /// `termStartEpochDay <= 0` 表示还没设学期起始日，无从推算。
    static func date(
        week: Int, day: Int, termStartEpochDay: Int64, calendar: Calendar = .current
    ) -> Date? {
        guard week >= 1, (1...7).contains(day), termStartEpochDay > 0 else { return nil }
        let start = EpochDay.date(from: termStartEpochDay, calendar: calendar)
        return calendar.date(byAdding: .day, value: (week - 1) * 7 + (day - 1), to: start)
    }

    static func mark(
        date: Date?,
        holidays: [String: HolidayDay],
        hidden: Set<String>,
        showHoliday: Bool,
        showRest: Bool,
        calendar: Calendar = .current
    ) -> Mark? {
        guard let date else { return nil }
        let key = dateKey(date, calendar: calendar)
        if hidden.contains(key) { return nil }
        guard let holiday = holidays[key] else { return nil }
        if holiday.off && showHoliday { return Mark(name: holiday.name, off: true) }
        if !holiday.off && showRest { return Mark(name: holiday.name, off: false) }
        return nil
    }

    /// 一次算好整周各列的标记，供 `TimetableGrid` 直接用。
    static func marksForWeek(
        week: Int,
        days: Int,
        termStartEpochDay: Int64,
        holidays: [String: HolidayDay],
        hidden: Set<String>,
        showHoliday: Bool,
        showRest: Bool,
        calendar: Calendar = .current
    ) -> [Int: Mark] {
        guard termStartEpochDay > 0 else { return [:] }
        var result: [Int: Mark] = [:]
        for day in 1...max(days, 1) {
            let dayDate = date(
                week: week, day: day, termStartEpochDay: termStartEpochDay, calendar: calendar
            )
            if let mark = mark(
                date: dayDate, holidays: holidays, hidden: hidden,
                showHoliday: showHoliday, showRest: showRest, calendar: calendar
            ) {
                result[day] = mark
            }
        }
        return result
    }

    /// 把 `[HolidayDay]` 转成按 `yyyy-MM-dd` 索引的字典
    static func index(_ days: [HolidayDay]) -> [String: HolidayDay] {
        var result: [String: HolidayDay] = [:]
        result.reserveCapacity(days.count)
        for day in days { result[day.date] = day }
        return result
    }
}
