import Foundation

// MARK: - 与 Kotlin `data/model/CourseAdjustment.kt` 一一对应

/// 单次课的临时调整（调课 / 停课）。
///
/// 和另外两种机制的区别：
///  · `CustomCourse` 是「凭空加一门课」，会一直存在；
///  · `hiddenCourses` 是「永久隐藏某个格子」，按 stableKey 生效，不区分周；
///  · 本类是「第 13 周周二 3-4 节这次不上了」这种一次性情况 ——
///    教务系统不会同步，而每周都隐藏又不合适。
struct CourseAdjustment: Codable, Hashable, Identifiable {
    static let kindSuspend = "suspend"
    static let kindMove = "move"

    /// 被调整的课程：用 stableKey 精确定位（含教师与教学班，避免同名课串台）
    var courseKey: String
    /// 课程名（冗余存一份，便于 UI 展示与课程改名后仍能识别）
    var courseName: String
    /// 生效周次，例如 13
    var week: Int
    /// suspend / move
    var kind: String
    /// 调整后的星期（1=周一 … 7=周日）
    var targetDayOfWeek: Int
    /// 调整后的起始节
    var targetStartPeriod: Int
    /// 调整后的结束节
    var targetEndPeriod: Int
    /// 调整后的地点（留空表示沿用原地点）
    var targetPlace: String
    /// 备注，例如「老师出差」「换到实验楼」
    var note: String
    /// 创建时间戳
    var createdAt: Int64

    var id: String { "\(courseKey)|\(week)|\(kind)" }

    var isSuspend: Bool { kind == Self.kindSuspend }
    var isMove: Bool { kind == Self.kindMove }

    init(
        courseKey: String, courseName: String, week: Int, kind: String,
        targetDayOfWeek: Int = 0, targetStartPeriod: Int = 0, targetEndPeriod: Int = 0,
        targetPlace: String = "", note: String = "", createdAt: Int64 = 0
    ) {
        self.courseKey = courseKey
        self.courseName = courseName
        self.week = week
        self.kind = kind
        self.targetDayOfWeek = targetDayOfWeek
        self.targetStartPeriod = targetStartPeriod
        self.targetEndPeriod = targetEndPeriod
        self.targetPlace = targetPlace
        self.note = note
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        courseKey = try c.decode(String.self, forKey: .courseKey)
        courseName = try c.decodeIfPresent(String.self, forKey: .courseName) ?? ""
        week = try c.decodeIfPresent(Int.self, forKey: .week) ?? 0
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? Self.kindSuspend
        targetDayOfWeek = try c.decodeIfPresent(Int.self, forKey: .targetDayOfWeek) ?? 0
        targetStartPeriod = try c.decodeIfPresent(Int.self, forKey: .targetStartPeriod) ?? 0
        targetEndPeriod = try c.decodeIfPresent(Int.self, forKey: .targetEndPeriod) ?? 0
        targetPlace = try c.decodeIfPresent(String.self, forKey: .targetPlace) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
    }

    /// 内容是否相同（忽略 createdAt）。
    /// 用于「表单没改就别再写一条」：再写一次会覆盖 createdAt，
    /// 也会让「同一周同一门课」看起来像又加了一条。
    func sameContent(as other: CourseAdjustment) -> Bool {
        courseKey == other.courseKey
            && week == other.week
            && kind == other.kind
            && targetDayOfWeek == other.targetDayOfWeek
            && targetStartPeriod == other.targetStartPeriod
            && targetEndPeriod == other.targetEndPeriod
            && targetPlace == other.targetPlace
            && note == other.note
    }
}

/// 课表格子的一项：正常课程，或被停课 / 被调走的占位。
///
/// 停课之后那一格不能是空白 —— 空白分不清「我停的」还是「数据丢了」，
/// 而且课不在网格上就点不到，想撤销也没入口。
struct ScheduleSlot: Identifiable {
    var course: CourseBlock
    /// 该格子是否已被停课（显示占位、不可启动）
    var suspended: Bool
    /// 该格子是否已被调走（显示占位、并提示调到哪）
    var movedAway: Bool
    /// 调走时的新位置说明，如「周四 第3-4节」
    var movedToText: String

    var id: String { course.stableKey }

    /// 是不是只是一个占位（被停或被调走），不参与「下一节课」等业务判断
    var isPlaceholder: Bool { suspended || movedAway }

    init(
        course: CourseBlock, suspended: Bool = false,
        movedAway: Bool = false, movedToText: String = ""
    ) {
        self.course = course
        self.suspended = suspended
        self.movedAway = movedAway
        self.movedToText = movedToText
    }
}

private let dayNamesSchedule = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

/// 把调课 / 停课规则套到课程列表上，得到「某一周实际该上的课」。
///
/// 不改原始 `CourseBlock`：教务缓存每次同步会全量覆盖，改进去等于白改；
/// 而这些调整是本地的、跨同步必须保留的，所以做成叠加层。
///
/// 处理顺序：
///   1. 先按周过滤出这一周本来就该上的课（★ 见下方注意）；
///   2. 剔除被 SUSPEND 的；
///   3. 把 MOVE 的目标位置作为新的一条追加进去（原位置已被剔除）。
///
/// 调课产生的新条目 weeks 会被收窄成只有这一周，避免目标位置在其它周也冒出来。
///
/// - Note: 上游 Kotlin 实现里第 1 步实际上并没有过滤（`!coversWeek` 分支仍然原样追加），
///   过滤责任在调用方。这里保持逐行一致，不擅自修正，避免和 Android 行为分叉。
func applyAdjustments(
    courses: [CourseBlock],
    adjustments: [CourseAdjustment],
    week: Int
) -> [ScheduleSlot] {
    if adjustments.isEmpty { return courses.map { ScheduleSlot(course: $0) } }

    let active = adjustments.filter { $0.week == week }
    if active.isEmpty { return courses.map { ScheduleSlot(course: $0) } }

    let suspendedKeys = Set(active.filter(\.isSuspend).map(\.courseKey))
    let moves = active.filter { $0.isMove && (1...7).contains($0.targetDayOfWeek) }

    var result: [ScheduleSlot] = []
    result.reserveCapacity(courses.count + moves.count)

    for c in courses {
        guard c.coversWeek(week) else {
            result.append(ScheduleSlot(course: c))
            continue
        }
        if suspendedKeys.contains(c.stableKey) {
            result.append(ScheduleSlot(course: c, suspended: true))
            continue
        }
        if let mv = moves.first(where: { $0.courseKey == c.stableKey }) {
            let dayName = (1...7).contains(mv.targetDayOfWeek)
                ? dayNamesSchedule[mv.targetDayOfWeek - 1]
                : "?"
            result.append(
                ScheduleSlot(
                    course: c,
                    movedAway: true,
                    movedToText: "\(dayName) 第\(mv.targetStartPeriod)-\(mv.targetEndPeriod)节"
                )
            )
            continue
        }
        result.append(ScheduleSlot(course: c))
    }

    for m in moves {
        guard let origin = courses.first(where: { $0.stableKey == m.courseKey }) else { continue }
        var moved = origin
        moved.place = m.targetPlace.isEmpty ? origin.place : m.targetPlace
        moved.dayOfWeek = m.targetDayOfWeek
        moved.startPeriod = m.targetStartPeriod
        moved.endPeriod = m.targetEndPeriod
        moved.weeks = [week]
        moved.weeksText = "第\(week)周"
        result.append(ScheduleSlot(course: moved))
    }

    return result
}
