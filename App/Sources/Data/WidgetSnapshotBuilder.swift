import Foundation

/// 生成 Widget 用的「今天上什么课」快照。
///
/// 纯逻辑，可单测：给定课表、设置和某一天，算出那天按时间排好的课。
enum WidgetSnapshotBuilder {

    static func make(
        schedule: CachedSchedule?,
        settings: AppSettings,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        guard let schedule else { return .empty }

        let week = EffectiveCourses.currentWeek(settings, calendar: calendar)
        let courses = EffectiveCourses.visibleCourses(settings, week: week)

        let today = isoWeekday(now, calendar: calendar)
        let periodTimes = settings.periodTimes()

        let todays = courses
            .filter { $0.dayOfWeek == today }
            .sorted { a, b in
                if a.startPeriod != b.startPeriod { return a.startPeriod < b.startPeriod }
                return a.name < b.name
            }
            .map { course -> WidgetSnapshot.Course in
                let start = periodTimes.first { $0.period == course.startPeriod }
                return WidgetSnapshot.Course(
                    name: course.name,
                    place: course.place,
                    timeText: start?.startText ?? "",
                    periodText: course.startPeriod == course.endPeriod
                        ? "第\(course.startPeriod)节"
                        : "\(course.startPeriod)-\(course.endPeriod)节",
                    dayIndex: course.dayOfWeek
                )
            }

        return WidgetSnapshot(
            studentName: schedule.student.name,
            week: week,
            updatedAt: Int64(now.timeIntervalSince1970 * 1000),
            courses: todays
        )
    }

    /// 1=周一 … 7=周日
    static func isoWeekday(_ date: Date, calendar: Calendar) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return ((weekday + 5) % 7) + 1
    }
}
