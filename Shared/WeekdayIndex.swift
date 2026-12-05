import Foundation

/// 星期换算与名称。
///
/// 这个 App 里同时存在三套星期约定，混用必错，所以全部收在这里：
///
/// | 约定 | 取值 | 谁用 |
/// |---|---|---|
/// | `Calendar.component(.weekday)` | 1=周日 … 7=周六 | 系统 API |
/// | 课表内部 | **1=周一 … 7=周日** | CourseBlock.dayOfWeek、周次推算 |
/// | 学习通座位接口 | **0=周一 … 6=周日** | `SeatAPI` 的 weekday 参数 |
///
/// 之前这三套写法散在 8 个文件里（7 个手抄的星期数组 + 4 处 `(weekday+5)%7`），
/// 改一处漏一处就会「周一显示成周日」。
enum WeekdayIndex {

    /// 周一 … 周日。需要按下标取用时请用 `names[day - 1]`。
    static let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    // MARK: - Calendar → 1=周一 … 7=周日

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

    // MARK: - Calendar → 0=周一 … 6=周日（学习通约定）

    /// 学习通座位接口的 `weekday` 参数：**0 = 周一**。
    ///
    /// 单独命名而不是复用 `mondayBased - 1`，就是为了让调用点一眼看出
    /// 这里用的是 0 起的那套，不会有人顺手把两套混着用。
    static func zeroBasedMonday(calendarWeekday: Int) -> Int {
        (calendarWeekday + 5) % 7
    }

    static func zeroBasedMonday(
        from date: Date,
        calendar: Calendar = .current
    ) -> Int {
        zeroBasedMonday(calendarWeekday: calendar.component(.weekday, from: date))
    }

    // MARK: - 1=周一 … 7=周日 → 名称

    static func shortName(_ day: Int) -> String {
        guard (1...7).contains(day) else { return "—" }
        return names[day - 1]
    }
}
