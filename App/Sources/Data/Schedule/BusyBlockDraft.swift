import Foundation

/// 「每周固定事务」的表单状态与校验。
///
/// 这些块会参与空闲时间块分析（`FreeBlockCalculator`），
/// 但不会显示在课表网格上 —— 它代表「我每周这个点有事」，不是一门课。
struct BusyBlockDraft: Equatable {
    enum ValidationError: LocalizedError, Equatable {
        case emptyTitle
        case badRange

        var errorDescription: String? {
            switch self {
            case .emptyTitle: return "名称不能为空"
            case .badRange: return "结束时间必须晚于开始时间"
            }
        }
    }

    var title: String = ""
    var dayOfWeek: Int = 1
    var startMinute: Int = 8 * 60
    var endMinute: Int = 9 * 60

    func validate() throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.emptyTitle
        }
        guard endMinute > startMinute,
              startMinute >= 0, endMinute <= 24 * 60 else {
            throw ValidationError.badRange
        }
    }

    func build(id: Int64) throws -> BusyBlock {
        try validate()
        return BusyBlock(
            id: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            dayOfWeek: dayOfWeek,
            startMin: startMinute,
            endMin: endMinute
        )
    }

    static func from(_ block: BusyBlock) -> BusyBlockDraft {
        BusyBlockDraft(
            title: block.title,
            dayOfWeek: block.dayOfWeek,
            startMinute: block.startMin,
            endMinute: block.endMin
        )
    }
}

/// 分钟数 ↔ 当天时间文本
enum MinuteClock {
    static func text(_ minutes: Int) -> String {
        let clamped = min(max(minutes, 0), 24 * 60)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    /// "HH:mm" / "H:mm" → 分钟数；非法返回 nil
    static func parse(_ text: String) -> Int? {
        let pieces = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard pieces.count == 2,
              let hour = Int(pieces[0]), let minute = Int(pieces[1]),
              (0...24).contains(hour), (0...59).contains(minute)
        else { return nil }
        let total = hour * 60 + minute
        return min(total, 24 * 60)
    }
}
