import Foundation

/// 星期换算。
///
/// `Calendar` 的 `weekday` 是 1=周日 … 7=周六，
/// 而课表里统一用 1=周一 … 7=周日 —— 差一个，手写 `- 1` 必错，收在这里。
enum WeekdayIndex {

    /// `Calendar` 的 weekday → 课表用的 1=周一 … 7=周日
    static func mondayBased(calendarWeekday: Int) -> Int {
        let normalized = ((calendarWeekday - 1) % 7 + 7) % 7  // 0=周日
        return normalized == 0 ? 7 : normalized
    }

    static func mondayBased(
        from date: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        mondayBased(calendarWeekday: calendar.component(.weekday, from: date))
    }

    /// 1=周一 … 7=周日 → 「周一」
    static func shortName(_ day: Int) -> String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        guard (1...7).contains(day) else { return "—" }
        return names[day - 1]
    }
}
