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
enum EffectiveCourses {

    /// 当前周的周次。
    /// - Parameter now: 计算基准时间。**必须允许注入**，否则测试会随运行日期漂移。
    /// - Returns: 0 表示无法确定（用户没设学期起始日），调用方应按「不按周过滤」处理
    static func currentWeek(
        _ settings: AppSettings,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        if settings.termStartEpochDay <= 0 { return 0 }
        let start = EpochDay.date(from: settings.termStartEpochDay, calendar: calendar)
        let week = TermCalculator.weekOf(termStart: start, today: now, calendar: calendar)
        return min(max(week, 0), settings.termWeeks)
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
        adjustments store: CourseAdjustmentStore = CourseAdjustmentStore()
    ) -> [CourseBlock] {
        let adjustments = store.load()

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

    /// 某一节具体的课是否已被本周停课 / 调走。
    ///
    /// 用于「已经排出去的闹钟」在响之前二次校验：
    /// 用户可能在上课前一分钟把课停了，那时通知已经排好，必须能拦住。
    static func isCancelled(
        _ settings: AppSettings,
        course: CourseBlock,
        week: Int? = nil,
        adjustments store: CourseAdjustmentStore = CourseAdjustmentStore()
    ) -> Bool {
        let w = week ?? currentWeek(settings)
        if w <= 0 { return false }
        let adjustments = store.load()
        if adjustments.isEmpty { return false }
        return adjustments.contains {
            $0.week == w && $0.courseKey == course.stableKey && ($0.isSuspend || $0.isMove)
        }
    }
}
