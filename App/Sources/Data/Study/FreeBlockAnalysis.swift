import Foundation

/// 一块连续的闲暇时间。
struct FreeBlock: Equatable, Identifiable {
    /// ≤ 30 分钟：碎片化
    static let frag = 0
    /// 30 分钟 – 2 小时：短空闲
    static let short = 1
    /// 2 小时以上：完整大段
    static let big = 2

    /// 1=周一
    var dayOfWeek: Int
    var startMin: Int
    var endMin: Int
    var category: Int
    /// 自动标注的推荐用途；无标注为 nil
    var tag: String?

    var minutes: Int { endMin - startMin }
    var id: String { "\(dayOfWeek)|\(startMin)|\(endMin)" }

    var categoryLabel: String {
        switch category {
        case Self.big: return "大段"
        case Self.short: return "短空闲"
        default: return "碎片"
        }
    }

    var timeText: String {
        String(format: "%02d:%02d-%02d:%02d", startMin / 60, startMin % 60, endMin / 60, endMin % 60)
    }
}

struct FreeBlockAnalysis: Equatable {
    /// 分析窗口：全周最早上课钟点 – 最晚下课钟点
    var dayWindowStart: Int
    var dayWindowEnd: Int
    var blocks: [FreeBlock]
    var totalFreeMinutes: Int
    var avgFreeMinutes: Int
    var bigCount: Int
    var bigMinutes: Int
    var shortCount: Int
    var shortMinutes: Int
    var fragCount: Int
    var fragMinutes: Int

    static let empty = FreeBlockAnalysis(
        dayWindowStart: 0, dayWindowEnd: 0, blocks: [],
        totalFreeMinutes: 0, avgFreeMinutes: 0,
        bigCount: 0, bigMinutes: 0, shortCount: 0, shortMinutes: 0,
        fragCount: 0, fragMinutes: 0
    )
}

/// 空闲时间块分析。
///
/// 窗口 = 作息表最早开始 → 最晚结束；窗口内除「上课 + 用户事务」外的连续段即空闲块。
/// 分类：≤30 分钟碎片、30 分钟–2 小时短空闲、2 小时以上大段。
/// 标注：与 12–14 点相交 → 适合午休（优先级最高）；上午大段 → 适合自习；下午/晚上大段 → 适合外出。
enum FreeBlockCalculator {

    static func analyze(
        courses: [CourseBlock],
        week: Int,
        periodTimes: [PeriodTime],
        weekDays: Int,
        busyBlocks: [BusyBlock] = []
    ) -> FreeBlockAnalysis {
        guard !periodTimes.isEmpty else { return .empty }

        let windowStart = periodTimes.map { $0.startHour * 60 + $0.startMinute }.min() ?? 0
        let windowEnd = periodTimes.map { $0.endHour * 60 + $0.endMinute }.max() ?? 0
        guard windowEnd > windowStart else { return .empty }

        let days = min(max(weekDays, 1), 7)
        let weekCourses = courses.filter { $0.coversWeek(week) }

        var blocks: [FreeBlock] = []
        for day in 1...days {
            let busy = mergedBusy(
                day: day, courses: weekCourses, periodTimes: periodTimes,
                busyBlocks: busyBlocks, windowStart: windowStart, windowEnd: windowEnd
            )

            var cursor = windowStart
            for interval in busy {
                if interval.start > cursor {
                    blocks.append(makeBlock(day: day, startMin: cursor, endMin: interval.start))
                }
                cursor = max(cursor, interval.end)
                if cursor >= windowEnd { break }
            }
            if cursor < windowEnd {
                blocks.append(makeBlock(day: day, startMin: cursor, endMin: windowEnd))
            }
        }

        var bigCount = 0, bigMinutes = 0
        var shortCount = 0, shortMinutes = 0
        var fragCount = 0, fragMinutes = 0
        for block in blocks {
            switch block.category {
            case FreeBlock.big:
                bigCount += 1; bigMinutes += block.minutes
            case FreeBlock.short:
                shortCount += 1; shortMinutes += block.minutes
            default:
                fragCount += 1; fragMinutes += block.minutes
            }
        }
        let total = blocks.reduce(0) { $0 + $1.minutes }

        return FreeBlockAnalysis(
            dayWindowStart: windowStart,
            dayWindowEnd: windowEnd,
            blocks: blocks,
            totalFreeMinutes: total,
            avgFreeMinutes: total / days,
            bigCount: bigCount, bigMinutes: bigMinutes,
            shortCount: shortCount, shortMinutes: shortMinutes,
            fragCount: fragCount, fragMinutes: fragMinutes
        )
    }

    /// 分类：>120 大段，>30 短空闲，否则碎片。
    static func category(forMinutes minutes: Int) -> Int {
        if minutes > 120 { return FreeBlock.big }
        if minutes > 30 { return FreeBlock.short }
        return FreeBlock.frag
    }

    static func makeBlock(day: Int, startMin: Int, endMin: Int) -> FreeBlock {
        let minutes = endMin - startMin
        let category = category(forMinutes: minutes)

        let noonStart = 12 * 60
        let noonEnd = 14 * 60
        let tag: String?
        if startMin < noonEnd && endMin > noonStart {
            // 与中午相交的优先级最高，哪怕跨度很大也先提示午休
            tag = "适合午休"
        } else if category == FreeBlock.big && endMin <= noonStart {
            tag = "适合自习"
        } else if category == FreeBlock.big && startMin >= noonStart {
            tag = "适合外出"
        } else {
            tag = nil
        }
        return FreeBlock(
            dayOfWeek: day, startMin: startMin, endMin: endMin,
            category: category, tag: tag
        )
    }

    // MARK: - 内部

    private struct Interval {
        var start: Int
        var end: Int
    }

    /// 某天的占用区间：课程按节换算成钟点 + 用户事务，裁剪到窗口内，合并重叠/紧邻。
    private static func mergedBusy(
        day: Int,
        courses: [CourseBlock],
        periodTimes: [PeriodTime],
        busyBlocks: [BusyBlock],
        windowStart: Int,
        windowEnd: Int
    ) -> [Interval] {
        var intervals: [Interval] = []

        for course in courses where course.dayOfWeek == day {
            intervals.append(
                Interval(
                    start: periodStartMin(periodTimes, period: course.startPeriod),
                    end: periodEndMin(periodTimes, period: course.endPeriod)
                )
            )
        }
        for block in busyBlocks where block.dayOfWeek == day {
            intervals.append(Interval(start: block.startMin, end: block.endMin))
        }

        let clipped = intervals
            .map { Interval(start: max($0.start, windowStart), end: min($0.end, windowEnd)) }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }

        var merged: [Interval] = []
        for interval in clipped {
            if var last = merged.last, interval.start <= last.end {
                last.end = max(last.end, interval.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(interval)
            }
        }
        return merged
    }

    /// 第 period 节的开始时刻（当日 0 点起分钟）。
    ///
    /// 上游按「数组下标」取（`pts.getOrNull(period - 1)`），这里先按 `period` 字段查，
    /// 查不到再退回下标 —— 两者在节次从 1 连续编号时完全等价（编辑器保证了这一点），
    /// 但节次表被手改成不连续时，按字段查不会算错。
    static func periodStartMin(_ periodTimes: [PeriodTime], period: Int) -> Int {
        guard let time = lookup(periodTimes, period: period) else { return 0 }
        return time.startHour * 60 + time.startMinute
    }

    static func periodEndMin(_ periodTimes: [PeriodTime], period: Int) -> Int {
        guard let time = lookup(periodTimes, period: period) else { return 0 }
        return time.endHour * 60 + time.endMinute
    }

    private static func lookup(_ periodTimes: [PeriodTime], period: Int) -> PeriodTime? {
        if let exact = periodTimes.first(where: { $0.period == period }) {
            return exact
        }
        let index = period - 1
        guard periodTimes.indices.contains(index) else { return nil }
        return periodTimes[index]
    }
}
