import Foundation

/// 「手动加一门课」的表单状态与校验。
///
/// 与 `CustomCourse` 的分工：这里负责**输入合法性**与字符串→模型的转换，
/// 模型本身只负责合并进课表（`toCourseBlock`）。
struct CustomCourseDraft: Equatable {
    enum RepeatMode: String, CaseIterable, Identifiable {
        case every
        case odd
        case even

        var id: String { rawValue }
        var label: String {
            switch self {
            case .every: return "每周"
            case .odd: return "单周"
            case .even: return "双周"
            }
        }
    }

    enum ValidationError: LocalizedError, Equatable {
        case emptyName
        case badPeriodRange
        case badWeekRange

        var errorDescription: String? {
            switch self {
            case .emptyName: return "课程名不能为空"
            case .badPeriodRange: return "结束节次不能早于开始节次"
            case .badWeekRange: return "结束周不能早于开始周"
            }
        }
    }

    var name: String = ""
    var place: String = ""
    var teacher: String = ""
    var dayOfWeek: Int = 1
    var startPeriod: Int = 1
    var endPeriod: Int = 2
    var startWeek: Int = 1
    var endWeek: Int = 16
    var repeatMode: RepeatMode = .every

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.emptyName
        }
        guard startPeriod <= endPeriod, startPeriod >= 1 else {
            throw ValidationError.badPeriodRange
        }
        guard startWeek <= endWeek, startWeek >= 1 else {
            throw ValidationError.badWeekRange
        }
    }

    func build() throws -> CustomCourse {
        try validate()
        return CustomCourse(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            place: place.trimmingCharacters(in: .whitespacesAndNewlines),
            teacher: teacher.trimmingCharacters(in: .whitespacesAndNewlines),
            dayOfWeek: dayOfWeek,
            startPeriod: startPeriod,
            endPeriod: endPeriod,
            startWeek: startWeek,
            endWeek: endWeek,
            oddOnly: repeatMode == .odd,
            evenOnly: repeatMode == .even
        )
    }

    /// 从已有课程回填（编辑用；目前只用于「再改一次」的初值）。
    static func from(_ course: CustomCourse) -> CustomCourseDraft {
        var draft = CustomCourseDraft()
        draft.name = course.name
        draft.place = course.place
        draft.teacher = course.teacher
        draft.dayOfWeek = course.dayOfWeek
        draft.startPeriod = course.startPeriod
        draft.endPeriod = course.endPeriod
        draft.startWeek = course.startWeek
        draft.endWeek = course.endWeek
        if course.oddOnly {
            draft.repeatMode = .odd
        } else if course.evenOnly {
            draft.repeatMode = .even
        } else {
            draft.repeatMode = .every
        }
        return draft
    }
}

/// 课程的本地可见性（隐藏 / 恢复）。
enum CourseVisibility {

    /// 切换某门课的隐藏状态，返回新集合。
    static func toggle(_ hidden: Set<String>, course: CourseBlock) -> Set<String> {
        var next = hidden
        if next.contains(course.stableKey) {
            next.remove(course.stableKey)
        } else {
            next.insert(course.stableKey)
        }
        return next
    }

    static func isHidden(_ hidden: Set<String>, course: CourseBlock) -> Bool {
        hidden.contains(course.stableKey)
    }

    /// 把隐藏集合解析成「stableKey → 课名」。课表里已经找不到的课名留空，
    /// 界面可以显示「已失效的隐藏项」，让用户能清掉。
    static func resolveNames(
        _ hidden: Set<String>, courses: [CourseBlock]
    ) -> [(key: String, name: String)] {
        let byKey = Dictionary(
            courses.map { ($0.stableKey, $0.name) }, uniquingKeysWith: { first, _ in first }
        )
        return hidden
            .map { ($0, byKey[$0] ?? "") }
            .sorted { lhs, rhs in
                let l = lhs.1.isEmpty ? lhs.0 : lhs.1
                let r = rhs.1.isEmpty ? rhs.0 : rhs.1
                return l < r
            }
    }
}
