import Foundation

/// 作息时间编辑器的纯逻辑。
///
/// 规则逐条对应上游 `SettingsEditors.kt` 的 `PeriodEditorDialog`：
///  · 时间格式 `^([01]?\d|2[0-3]):([0-5]\d)$` —— 小时 1~2 位、0-23，分钟必须 2 位、00-59；
///    `24:00` 不合法（分钟位就过不了）；
///  · 保存时按行序重排节次号（1、2、3…），不保留用户原来的节次编号；
///  · 新增一节：接在最后一节结束后 +5 分钟开始、48 分钟后结束？—— 不，是 40 分钟长；
///  · 至少保留一节，只剩一节时不允许删。
enum PeriodTimeEditor {

    struct Entry: Equatable {
        var start: String
        var end: String
    }

    enum ValidationError: LocalizedError, Equatable {
        case badFormat(row: Int)

        var errorDescription: String? {
            switch self {
            case .badFormat(let row): return "第 \(row) 节时间格式应为 HH:mm，如 08:00"
            }
        }
    }

    /// 新增一节的默认时长
    static let appendedDurationMinutes = 40
    /// 新增一节的间隔
    static let appendedGapMinutes = 5

    // MARK: - 格式化

    static func format(hour: Int, minute: Int) -> String {
        String(format: "%02d:%02d", hour, minute)
    }

    static func entries(from periods: [PeriodTime]) -> [Entry] {
        periods
            .sorted { $0.period < $1.period }
            .map { Entry(start: $0.startText, end: $0.endText) }
    }

    /// 解析 "HH:mm"。等价于上游的正则 `^([01]?\d|2[0-3]):([0-5]\d)$`。
    static func parse(_ text: String) -> (hour: Int, minute: Int)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let pieces = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard pieces.count == 2 else { return nil }

        let hourText = String(pieces[0])
        let minuteText = String(pieces[1])

        guard !hourText.isEmpty, hourText.count <= 2 else { return nil }
        guard minuteText.count == 2 else { return nil }
        guard hourText.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        guard minuteText.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }

        guard let hour = Int(hourText), (0...23).contains(hour) else { return nil }
        guard let minute = Int(minuteText), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }

    // MARK: - 编辑操作

    /// 追加一节：最后一节的结束时间 +5 分钟开始，40 分钟长；跨零点自动环绕。
    static func appended(after entries: [Entry]) -> Entry {
        let tail = entries.last?.end ?? format(hour: 8, minute: 40)
        let parsed = parse(tail) ?? (hour: 8, minute: 40)
        let tailMinutes = parsed.hour * 60 + parsed.minute

        let startMinutes = (tailMinutes + appendedGapMinutes) % (24 * 60)
        let endMinutes = (startMinutes + appendedDurationMinutes) % (24 * 60)
        return Entry(
            start: format(hour: startMinutes / 60, minute: startMinutes % 60),
            end: format(hour: endMinutes / 60, minute: endMinutes % 60)
        )
    }

    /// 删掉某一行。只剩一节时不允许删（与上游一致）。
    static func removing(_ entries: [Entry], at index: Int) -> [Entry] {
        guard entries.count > 1, entries.indices.contains(index) else { return entries }
        var copy = entries
        copy.remove(at: index)
        return copy
    }

    /// 校验并生成最终作息表。节次号按行序重排为 1、2、3…
    static func build(_ entries: [Entry]) throws -> [PeriodTime] {
        var periods: [PeriodTime] = []
        periods.reserveCapacity(entries.count)

        for (index, entry) in entries.enumerated() {
            guard let start = parse(entry.start), let end = parse(entry.end) else {
                throw ValidationError.badFormat(row: index + 1)
            }
            periods.append(
                PeriodTime(
                    period: index + 1,
                    startHour: start.hour, startMinute: start.minute,
                    endHour: end.hour, endMinute: end.minute
                )
            )
        }
        return periods
    }

    /// 对比两组作息是否一致（保存按钮据此决定是否可点）。
    static func isUnchanged(_ entries: [Entry], comparedTo periods: [PeriodTime]) -> Bool {
        entries == self.entries(from: periods)
    }
}
