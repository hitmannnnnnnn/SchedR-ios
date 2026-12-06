import Foundation

/// 「教务课表 + 用户手动添加的课程」的统一合并入口。
///
/// 原项目里每个「取课的地方」都要自己记得拼一次 `+ customCourses`，
/// 结果只有课表页记得，日程页 / 小组件 / 上课提醒全漏了。
/// 收敛到一处后，以后再加取课点只要调这个函数就不会再漏。
func mergedCourses(_ schedule: CachedSchedule?, _ settings: AppSettings) -> [CourseBlock] {
    let official = schedule?.courses ?? []
    // 没有手动课程时直接返回原列表，不额外拷一份，保持快路径
    if settings.customCourses.isEmpty { return official }
    return official + settings.customCourses.map { $0.toCourseBlock() }
}

/// 「本周实际要上的课」统一入口。
///
/// 为什么需要这一层：原来只有 UI 调 applyAdjustments 处理停课与调课，
/// 三个通知链路都只用了 mergedCourses，于是出现「课已经停了，通知照样提示
/// 3 分钟后上课」的 bug —— 两边口径不一致。
///
/// 这一层做三件事：
///   ① mergedCourses：教务缓存 + 手动添加的课
///   ② applyAdjustments：剔除本周被停课的、把调课挪到新位置
///   ③ 滤掉占位条目 —— 占位是给 UI 点进去撤销用的，通知和闹钟不该当真课
/// 「现在是学期里的哪个阶段」。
///
/// 之前这件事被算了三遍，而且结果不一致：
///  · `currentWeek` 把周次**夹到** `termWeeks` —— 学期结束后仍返回第 16 周；
///  · `AgendaBuilder.isInTerm` 用未夹取的周次判断 —— 学期结束后返回「不在学期内」。
/// 于是同一时刻课表页显示「第 16 周有课」，日程页说「学期已结束」。
///
/// 现在统一由 `EffectiveCourses.phase` 判定，两处都从它派生。
enum TermPhase: Equatable {
    /// 还没设学期起始日，无法判断
    case unknown
    /// 已设起始日，但今天还没到开学
    case beforeStart
    /// 学期进行中
    case active(week: Int)
    /// 学期已结束；`week` 是**真实**周次（可能大于 `termWeeks`）
    case afterEnd(week: Int)

    var isActive: Bool {
        if case .active = self { return true }
        return false
    }

    /// 用于界面的短说明；学期进行中时返回 nil（不需要提示）
    var bannerText: String? {
        switch self {
        case .unknown:
            return "还没设置学期起始日，周次按校历推算"
        case .beforeStart:
            return "还没开学，显示的是第 1 周课表"
        case .active:
            return nil
        case .afterEnd(let week):
            return "学期已结束（今天已到第 \(week) 周），显示的是最后一周课表"
        }
    }
}

enum EffectiveCourses {

    /// 当前处于学期的哪个阶段。**这是唯一判定处**，其它地方都从它派生。
    static func phase(
        _ settings: AppSettings,
        term: TermSpec? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TermPhase {
        let start = effectiveStart(settings, term: term, calendar: calendar)
        return phase(
            termStartEpochDay: start.epochDay,
            termWeeks: settings.termWeeks,
            now: now,
            calendar: calendar
        )
    }

    /// 实际使用的学期起始日。
    ///
    /// ★ 用户没设起始日时**按校历推算**（`TermCalculator.defaultTermStart`），
    ///   而不是当成「未知」返回 0 周。旧实现直接返回 0，导致课表页显示
    ///   「第 0 周」、且不按周过滤把整学期所有课都堆出来 —— 真机上就是这个现象。
    ///
    /// - Returns: `derived == true` 表示这是推算值，界面应当说明来源。
    static func effectiveStart(
        _ settings: AppSettings,
        term: TermSpec? = nil,
        calendar: Calendar = .current
    ) -> (epochDay: Int64, derived: Bool) {
        if settings.termStartEpochDay > 0 {
            return (settings.termStartEpochDay, false)
        }
        let spec: TermSpec
        if let term {
            spec = term
        } else if settings.termStartXnm > 0 {
            spec = TermSpec(xnm: settings.termStartXnm, term: max(settings.termStartTerm, 1))
        } else {
            spec = TermCalculator.autoTerm(calendar: calendar)
        }
        let start = TermCalculator.defaultTermStart(
            xnm: spec.xnm, term: spec.term, calendar: calendar
        )
        return (EpochDay.day(from: start, calendar: calendar), true)
    }

    /// 不依赖 `AppSettings` 的版本，给只有原始参数的地方用（例如日程页）。
    static func phase(
        termStartEpochDay: Int64,
        termWeeks: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> TermPhase {
        guard termStartEpochDay > 0 else { return .unknown }
        let start = EpochDay.date(from: termStartEpochDay, calendar: calendar)
        let todayStart = calendar.startOfDay(for: now)
        let startDay = calendar.startOfDay(for: start)
        if todayStart < startDay { return .beforeStart }

        let week = TermCalculator.weekOf(termStart: start, today: now, calendar: calendar)
        if week > termWeeks { return .afterEnd(week: week) }
        return .active(week: week)
    }

    /// 当前周的周次。
    /// - Parameter now: 计算基准时间。**必须允许注入**，否则测试会随运行日期漂移。
    /// - Returns: 0 表示无法确定（用户没设学期起始日），调用方应按「不按周过滤」处理
    static func currentWeek(
        _ settings: AppSettings,
        term: TermSpec? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        switch phase(settings, term: term, now: now, calendar: calendar) {
        case .unknown:
            return 0
        case .beforeStart:
            return 1
        case .active(let week):
            return week
        case .afterEnd:
            // 学期结束后仍可浏览，夹到最后一击显示
            return settings.termWeeks
        }
    }

    /// 取「本周真正要上」的课。
    /// - Parameter week: 指定周次；nil 表示按当前日期自动推算
    static func forWeek(
        _ settings: AppSettings,
        week: Int? = nil,
        cache: ScheduleCache = ScheduleCache(),
        adjustments store: CourseAdjustmentStore = CourseAdjustmentStore()
    ) -> [CourseBlock] {
        // ① 教务缓存 + 手动添加
        let merged = mergedCourses(cache.load(), settings)
        if merged.isEmpty { return [] }

        // ② 停课 / 调课规则
        let adjustments = store.load()
        let w = week ?? currentWeek(settings)

        // ③ 套规则，并把占位滤掉。
        //
        //   两个「不做」的条件都要显式处理，且都必须继续往下走去滤 hiddenCourses：
        //     · adjustments 为空   → 没有规则可套，用原列表
        //     · w <= 0（周次未知） → 不能套 applyAdjustments，因为它内部按
        //       coversWeek(week) 判断，传 0 会把所有课当成「本周不上」，通知会全部消失。
        //       这时保持「全部课程都算本周」的旧行为。
        let afterAdjust: [CourseBlock]
        if adjustments.isEmpty || w <= 0 {
            afterAdjust = merged
        } else {
            afterAdjust = applyAdjustments(courses: merged, adjustments: adjustments, week: w)
                .filter { !$0.isPlaceholder }
                .map { $0.course }
        }

        // ④ 永久隐藏（hiddenCourses）也要滤掉 —— 与停课同属「这门课这周不上」。
        //
        //   注意 stableKey 含 dayOfWeek / startPeriod / endPeriod，
        //   所以调课产生的新位置 stableKey 与原位不同 ——
        //   隐藏原位不会连带隐藏调课后的新位置，这是想要的行为。
        if settings.hiddenCourses.isEmpty { return afterAdjust }
        return afterAdjust.filter { !settings.hiddenCourses.contains($0.stableKey) }
    }

    /// 「这一周实际显示在课表上的课」——**核心实现**，输入是已合并好的课程列表。
    ///
    /// `forWeek` 只负责套停课/调课/隐藏规则，**不按周过滤** —— 上游
    /// `applyAdjustments` 也没过滤，过滤责任在调用方。这里是唯一补上
    /// `coversWeek` 的地方，课表页、通知、Widget 都应当走它，避免口径不一致。
    ///
    /// - Note: 用这个版本而不是磁盘版本，可以避免「内存里已有课表却去读盘」，
    ///   也能让纯逻辑测试完全不依赖文件系统。
    static func visibleCourses(
        _ settings: AppSettings,
        courses: [CourseBlock],
        week: Int,
        adjustments: [CourseAdjustment]
    ) -> [CourseBlock] {
        let adjusted: [CourseBlock]
        if adjustments.isEmpty || week <= 0 {
            adjusted = courses
        } else {
            adjusted = applyAdjustments(courses: courses, adjustments: adjustments, week: week)
                .filter { !$0.isPlaceholder }
                .map { $0.course }
        }

        let afterHidden = settings.hiddenCourses.isEmpty
            ? adjusted
            : adjusted.filter { !settings.hiddenCourses.contains($0.stableKey) }

        if week <= 0 { return afterHidden }
        return afterHidden.filter { $0.coversWeek(week) }
    }

    /// 从存储读调整规则的版本（给没有内存态的调用方用）。
    static func visibleCourses(
        _ settings: AppSettings,
        courses: [CourseBlock],
        week: Int,
        adjustments store: CourseAdjustmentStore = CourseAdjustmentStore()
    ) -> [CourseBlock] {
        visibleCourses(settings, courses: courses, week: week, adjustments: store.load())
    }

    /// 从磁盘课表缓存读的便利版本（给没有内存态的调用方用）。
    static func visibleCourses(
        _ settings: AppSettings,
        week: Int,
        cache: ScheduleCache = ScheduleCache(),
        adjustments store: CourseAdjustmentStore = CourseAdjustmentStore()
    ) -> [CourseBlock] {
        let merged = mergedCourses(cache.load(), settings)
        return visibleCourses(settings, courses: merged, week: week, adjustments: store)
    }

}
