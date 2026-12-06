import Foundation

/// 「调课 / 停课」表单的校验与构造。
///
/// 模型（`CourseAdjustment`）与叠加逻辑（`applyAdjustments`）早就存在且有测试，
/// 但界面里一直没有创建入口 —— 用户根本用不了调课/停课。
/// 这个草稿类型负责把界面输入变成合法规则。
struct CourseAdjustmentDraft: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case suspend
        case move

        var id: String { rawValue }
        var label: String {
            switch self {
            case .suspend: return "停课"
            case .move: return "调课"
            }
        }
    }

    enum ValidationError: LocalizedError, Equatable {
        case badWeek
        case badDay
        case badPeriods

        var errorDescription: String? {
            switch self {
            case .badWeek: return "周次不合法"
            case .badDay: return "星期不合法"
            case .badPeriods: return "结束节次不能早于开始节次"
            }
        }
    }

    var kind: Kind = .suspend
    var week: Int = 1
    /// 仅调课用
    var targetDay: Int = 1
    var targetStartPeriod: Int = 1
    var targetEndPeriod: Int = 2
    var targetPlace: String = ""
    var note: String = ""

    func validate() throws {
        guard week >= 1 else { throw ValidationError.badWeek }
        guard kind == .suspend || (1...7).contains(targetDay) else {
            throw ValidationError.badDay
        }
        if kind == .move {
            guard targetStartPeriod >= 1, targetEndPeriod >= targetStartPeriod else {
                throw ValidationError.badPeriods
            }
        }
    }

    /// - Parameter now: 创建时间戳；注入是为了测试可复现
    func build(
        course: CourseBlock,
        now: Date = Date()
    ) throws -> CourseAdjustment {
        try validate()
        return CourseAdjustment(
            courseKey: course.stableKey,
            courseName: course.name,
            week: week,
            kind: kind == .suspend ? CourseAdjustment.kindSuspend : CourseAdjustment.kindMove,
            targetDayOfWeek: kind == .move ? targetDay : 0,
            targetStartPeriod: kind == .move ? targetStartPeriod : 0,
            targetEndPeriod: kind == .move ? targetEndPeriod : 0,
            targetPlace: kind == .move ? targetPlace.trimmingCharacters(in: .whitespaces) : "",
            note: note.trimmingCharacters(in: .whitespaces),
            createdAt: Int64(now.timeIntervalSince1970 * 1000)
        )
    }

    /// 从已有规则回填（「改一下上周那条」用）
    static func from(_ item: CourseAdjustment) -> CourseAdjustmentDraft {
        var draft = CourseAdjustmentDraft()
        draft.kind = item.isSuspend ? .suspend : .move
        draft.week = item.week
        draft.targetDay = item.targetDayOfWeek == 0 ? 1 : item.targetDayOfWeek
        draft.targetStartPeriod = item.targetStartPeriod == 0 ? 1 : item.targetStartPeriod
        draft.targetEndPeriod = item.targetEndPeriod == 0
            ? draft.targetStartPeriod
            : item.targetEndPeriod
        draft.targetPlace = item.targetPlace
        draft.note = item.note
        return draft
    }
}
