import Foundation

/// 上课提醒的排期计算。
///
/// 纯逻辑，不碰 `UserNotifications` —— 这样可以在 CI 里直接测，
/// 不需要模拟器权限弹窗。
///
/// iOS 与 Android 的关键差异：
///  · Android 能靠前台服务/精确闹钟「到点现算」；
///  · iOS 只能**提前把未来若干天的通知一次性排好**（系统上限 64 条待发），
///    所以这里按 `horizonDays` 生成，App 每次进入前台或同步成功后重排。
enum ReminderPlanner {

    enum Kind: String, CaseIterable {
        /// 课前 N 分钟
        case before
        /// 上课时刻
        case start
        /// 下课
        case end
    }

    struct Planned: Equatable, Identifiable {
        let courseName: String
        let place: String
        let fireDate: Date
        let kind: Kind

        var id: String {
            "\(kind.rawValue)|\(courseName)|\(Int(fireDate.timeIntervalSince1970))"
        }
    }

    /// 生成未来 `horizonDays` 天内所有该发的提醒。
    static func plan(
        settings: AppSettings,
        courses: [CourseBlock],
        term: TermSpec,
        horizonDays: Int = 7,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Planned] {
        guard settings.classReminderEnabled, horizonDays > 0 else { return [] }

        let termStart = settings.termStart(for: term, calendar: calendar)
        let periodTimes = settings.periodTimes()
        let today = calendar.startOfDay(for: now)
        var result: [Planned] = []

        for offset in 0..<horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }

            let week = TermCalculator.weekOf(termStart: termStart, today: day, calendar: calendar)
            guard week >= 1, week <= settings.termWeeks else { continue }

            let weekday = isoWeekday(day, calendar: calendar)
            for course in courses where course.dayOfWeek == weekday && course.coversWeek(week) {
                if settings.classReminderBefore,
                   let start = periodDate(
                       on: day, periodTimes: periodTimes,
                       period: course.startPeriod, isEnd: false, calendar: calendar
                   ) {
                    let fire = start.addingTimeInterval(
                        -Double(settings.classReminderAdvanceMinutes) * 60
                    )
                    if fire > now {
                        result.append(
                            Planned(courseName: course.name, place: course.place,
                                    fireDate: fire, kind: .before)
                        )
                    }
                }

                if settings.classReminderOnStart,
                   let start = periodDate(
                       on: day, periodTimes: periodTimes,
                       period: course.startPeriod, isEnd: false, calendar: calendar
                   ), start > now {
                    result.append(
                        Planned(courseName: course.name, place: course.place,
                                fireDate: start, kind: .start)
                    )
                }

                if settings.classReminderOnEnd,
                   let end = periodDate(
                       on: day, periodTimes: periodTimes,
                       period: course.endPeriod, isEnd: true, calendar: calendar
                   ), end > now {
                    result.append(
                        Planned(courseName: course.name, place: course.place,
                                fireDate: end, kind: .end)
                    )
                }
            }
        }

        return result.sorted { $0.fireDate < $1.fireDate }
    }

    // MARK: - 工具（internal，供测试）

    /// 1=周一 … 7=周日。`Calendar.weekday` 是 1=周日 … 7=周六，需要换算。
    static func isoWeekday(_ date: Date, calendar: Calendar) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return ((weekday + 5) % 7) + 1
    }

    /// 某天某一节的开始/结束时刻。
    static func periodDate(
        on day: Date,
        periodTimes: [PeriodTime],
        period: Int,
        isEnd: Bool,
        calendar: Calendar
    ) -> Date? {
        guard let time = periodTimes.first(where: { $0.period == period }) else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = isEnd ? time.endHour : time.startHour
        components.minute = isEnd ? time.endMinute : time.startMinute
        components.second = 0
        return calendar.date(from: components)
    }
}
