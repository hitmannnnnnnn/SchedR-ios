import Foundation

/// 日程页（今日时间轴）的纯逻辑。
///
/// 逐条对应上游 `ui/agenda/AgendaScreen.kt` 的 `buildRows` 与周边计算：
///  · 每节课标成 已结束 / 进行中 / 下一节 / 稍后
///  · 在「此刻」之前的第一节课前插一条分隔行
///  · 进行中的课给出进度（0…1），按分钟算
enum AgendaBuilder {

    enum SlotState: String, Equatable {
        case done
        case ongoing
        case next
        case later
    }

    struct CourseRow: Equatable {
        var course: CourseBlock
        var startText: String
        var endText: String
        var state: SlotState
        /// 0…1；只有进行中的课才有意义
        var progress: Double
    }

    enum Row: Equatable {
        case course(CourseRow)
        /// 「现在」分隔线
        case now

        var courseRow: CourseRow? {
            if case .course(let row) = self { return row }
            return nil
        }
    }

    // MARK: - 时间轴

    static func buildRows(
        courses: [CourseBlock],
        periodTimes: [PeriodTime],
        now: Date,
        calendar: Calendar = .current
    ) -> [Row] {
        guard !courses.isEmpty, !periodTimes.isEmpty else { return [] }
        let nowMinutes = minutes(of: now, calendar: calendar)

        var rows: [Row] = []
        var insertedNow = false
        var nextMarked = false

        for course in courses.sorted(by: { $0.startPeriod < $1.startPeriod }) {
            guard let start = startMinutes(periodTimes, course.startPeriod, fallbackIndex: true)
            else { continue }
            let end = endMinutes(periodTimes, course.endPeriod, fallbackIndex: true) ?? start

            if !insertedNow && nowMinutes < start {
                rows.append(.now)
                insertedNow = true
            }

            let state: SlotState
            if nowMinutes >= start && nowMinutes <= end {
                state = .ongoing
            } else if nowMinutes > end {
                state = .done
            } else if !nextMarked {
                nextMarked = true
                state = .next
            } else {
                state = .later
            }

            let total = max(end - start, 1)
            let done = min(max(nowMinutes - start, 0), total)
            let progress = Double(done) / Double(total)

            rows.append(
                .course(
                    CourseRow(
                        course: course,
                        startText: clock(start),
                        endText: clock(end),
                        state: state,
                        progress: progress
                    )
                )
            )
        }
        return rows
    }

    // MARK: - 派生数据

    /// 此刻正在上的第几节（1 起）；课间或没课返回 0
    static func activePeriod(
        periodTimes: [PeriodTime],
        now: Date,
        calendar: Calendar = .current
    ) -> Int {
        let nowMinutes = minutes(of: now, calendar: calendar)
        if let index = periodTimes.firstIndex(where: {
            let start = $0.startHour * 60 + $0.startMinute
            let end = $0.endHour * 60 + $0.endMinute
            return nowMinutes >= start && nowMinutes <= end
        }) {
            return index + 1
        }
        return 0
    }

    /// 「08:00 – 17:30」；没课返回 nil
    static func timeRangeText(
        courses: [CourseBlock],
        periodTimes: [PeriodTime]
    ) -> String? {
        guard let first = courses.map(\.startPeriod).min(),
              let last = courses.map(\.endPeriod).max(),
              let start = startMinutes(periodTimes, first, fallbackIndex: true),
              let end = endMinutes(periodTimes, last, fallbackIndex: true)
        else { return nil }
        return "\(clock(start)) – \(clock(end))"
    }

    /// 今日节次点阵：有课的节给课名，空节给 nil。
    /// 至少 8 个点，最多 12 个（和上游一致）。
    static func periodDots(courses: [CourseBlock], dotCount: Int? = nil) -> [String?] {
        let maxEnd = courses.map(\.endPeriod).max() ?? 8
        let count = min(max(dotCount ?? max(8, maxEnd), 1), 12)
        return (1...count).map { period in
            courses.first { course in
                period >= course.startPeriod && period <= course.endPeriod
            }?.name
        }
    }

    /// 今日课程：套完停课/调课规则、去掉占位、只留今天、按节次排序。
    ///
    /// ★ 顺序很关键：**先吃全周课程再套规则**，最后才按今天筛。
    ///   调课可以把别的日子的课挪到今天，如果先按今天过滤，
    ///   `applyAdjustments` 就找不到源课程，调进来的课会凭空消失。
    static func todayCourses(
        courses: [CourseBlock],
        adjustments: [CourseAdjustment],
        hidden: Set<String>,
        week: Int,
        dayOfWeek: Int
    ) -> [CourseBlock] {
        let base = courses.filter { $0.coversWeek(week) && !hidden.contains($0.stableKey) }
        let adjusted = applyAdjustments(courses: base, adjustments: adjustments, week: week)
        return adjusted
            .filter { !$0.isPlaceholder }
            .map(\.course)
            .filter { $0.dayOfWeek == dayOfWeek && $0.coversWeek(week) }
            .sorted { $0.startPeriod < $1.startPeriod }
    }

    /// 今天是否在学期内（已开学且周次没超）
    ///
    /// 直接复用 `EffectiveCourses.phase` —— 之前这里自己算了一遍，
    /// 和课表页的 `currentWeek`（会把周次夹到 termWeeks）口径不一致，
    /// 导致学期结束后两个页面对同一天给出不同答案。
    static func isInTerm(
        termStartEpochDay: Int64,
        today: Date,
        termWeeks: Int,
        calendar: Calendar = .current
    ) -> Bool {
        EffectiveCourses.phase(
            termStartEpochDay: termStartEpochDay,
            termWeeks: termWeeks,
            now: today,
            calendar: calendar
        ).isActive
    }

    /// 按设置判定「今天在不在学期内」。
    ///
    /// ★ 必须用 `EffectiveCourses.phase(settings:)`：用户没手动设起始日时
    ///   `settings.termStartEpochDay` 是 0，直接拿 0 去算会把每一天都判成
    ///   「不在学期内」，日程页于是永远显示「今天没有课」——真机上就是这个现象
    ///   （课表页用的是推算值，所以两边曾经不一致）。
    static func isInTerm(
        settings: AppSettings,
        today: Date,
        calendar: Calendar = .current
    ) -> Bool {
        EffectiveCourses.phase(settings, now: today, calendar: calendar).isActive
    }

    // MARK: - 工具

    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// 取某节次的开始分钟。
    ///
    /// 与 `FreeBlockCalculator` 保持同一约定：**先按 `period` 字段查，
    /// 查不到再退回数组下标**。上游这些地方统一用下标（`pts.getOrNull(p - 1)`），
    /// 节次不连续时会取错节；这里两种都支持，连续编号时结果完全一致。
    static func startMinutes(
        _ periodTimes: [PeriodTime], _ period: Int, fallbackIndex: Bool
    ) -> Int? {
        if let hit = periodTimes.first(where: { $0.period == period }) {
            return hit.startHour * 60 + hit.startMinute
        }
        guard fallbackIndex, period >= 1, period <= periodTimes.count else { return nil }
        let item = periodTimes[period - 1]
        return item.startHour * 60 + item.startMinute
    }

    static func endMinutes(
        _ periodTimes: [PeriodTime], _ period: Int, fallbackIndex: Bool
    ) -> Int? {
        if let hit = periodTimes.first(where: { $0.period == period }) {
            return hit.endHour * 60 + hit.endMinute
        }
        guard fallbackIndex, period >= 1, period <= periodTimes.count else { return nil }
        let item = periodTimes[period - 1]
        return item.endHour * 60 + item.endMinute
    }
}
