import CoreGraphics
import Foundation

/// 课表表头日期条上的一天。
///
/// 参考 XDYOU（traintime_pda）的日程表：表头不是只写「一二三四五」，
/// 而是「周几 + 具体日号」，今天用实心圆包住 —— 这样一眼就知道
/// 现在看的是哪一周的哪一天，不用再回顶部数格子。
struct TimetableDay: Identifiable, Equatable {
    /// 1=周一 … 7=周日
    let day: Int
    /// 「一」「二」…（今天显示「今天」）
    let weekdayText: String
    /// 日号，如「7」
    let dateText: String
    let isToday: Bool

    var id: Int { day }
}

/// 周次 ↔ 日期换算（纯函数，可测试）。
///
/// 需要它是因为网格上的列是「周一…周日」，而用户点的是「第 N 周」，
/// 两者之间少了一次「第 N 周周一到底是几号」的换算。
enum WeekDates {

    /// 第 1 周周一的 epoch day。
    ///
    /// 学期起始日本身不一定落在周一（用户可以手填任意一天），
    /// 所以先按起始日的星期回退到那一周的周一，保证列与星期对齐。
    static func firstMonday(termStartEpochDay: Int64, calendar: Calendar = .current) -> Int64? {
        guard termStartEpochDay > 0 else { return nil }
        let start = EpochDay.date(from: termStartEpochDay, calendar: calendar)
        let weekday = WeekdayIndex.mondayBased(from: start, calendar: calendar)
        guard let monday = calendar.date(byAdding: .day, value: -(weekday - 1), to: start) else {
            return nil
        }
        return EpochDay.day(from: monday, calendar: calendar)
    }

    /// 某周从周一起的若干天。
    /// - Parameter count: 5（隐藏周末）或 7
    static func days(
        week: Int,
        termStartEpochDay: Int64,
        count: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [TimetableDay] {
        guard let monday = firstMonday(termStartEpochDay: termStartEpochDay, calendar: calendar),
              count > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        let base = monday + Int64(max(week, 1) - 1) * 7
        return (1...count).map { day in
            let epoch = base + Int64(day - 1)
            let date = EpochDay.date(from: epoch, calendar: calendar)
            let isToday = calendar.startOfDay(for: date) == today
            return TimetableDay(
                day: day,
                weekdayText: isToday ? "今天" : WeekDates.weekdaySymbol(day),
                dateText: "\(calendar.component(.day, from: date))",
                isToday: isToday
            )
        }
    }

    /// 表头左上角的月份标签（该周周一的月份）。
    static func monthText(
        week: Int,
        termStartEpochDay: Int64,
        calendar: Calendar = .current
    ) -> String? {
        guard let monday = firstMonday(termStartEpochDay: termStartEpochDay, calendar: calendar) else {
            return nil
        }
        let epoch = monday + Int64(max(week, 1) - 1) * 7
        let date = EpochDay.date(from: epoch, calendar: calendar)
        return "\(calendar.component(.month, from: date))月"
    }

    /// 「一」「二」…（列宽只有 40 多点的窄表头，不带「周」字）
    static func weekdaySymbol(_ day: Int) -> String {
        guard (1...7).contains(day) else { return "?" }
        return String(WeekdayIndex.names[day - 1].suffix(1))
    }
}

/// 教室文字拆成「楼 + 房间号」。
///
/// 教务给的是 `teachingBuildingName + classroomName` 直接拼起来的，
/// 例如「第二公共教学楼A-506」。整串塞进 48pt 宽的格子里必然被截成
/// 「第二公…」，用户就看不到真正要去的房间了。
///
/// 所以按「末尾的房间号」切开：房间号（A-506 / 101 / 1-101）用大一号的字
/// 单独显示，楼名用小字放下面。拆不出来（例如「体育馆」「祥云运动场」）
/// 就原样返回，由调用方按普通文本处理。
enum PlaceText {

    struct Parts: Equatable {
        /// 楼的简称（一公教 / 二公教 …），可能为空
        let building: String
        /// 房间号或完整地点
        let room: String

        /// 拼成一行，如「二公教 A-506」；只有房间号时就是「A-506」
        var summary: String {
            if building.isEmpty { return room }
            if room.isEmpty { return building }
            return "\(building) \(room)"
        }
    }

    /// 楼的简称对照表。
    ///
    /// 教务给的全称在 48pt 宽的格子里放不下，而学生日常说的都是
    /// 「一公教」「二公教」（第一/第二公共教学楼的简称）。
    private static let digits = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]

    /// 把全称缩成学生嘴里的叫法；认不出来的原样返回（例如「体育馆」）。
    static func abbreviate(_ building: String) -> String {
        let text = building.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return "" }

        for (index, digit) in digits.enumerated() {
            // 第一公共教学楼 → 一公教
            if text == "第\(digit)公共教学楼" { return "\(digit)公教" }
            // 第一教学楼 → 一教
            if text == "第\(digit)教学楼" { return "\(digit)教" }
            // 第一公共教学楼A座 → 一公教A座
            if text.hasPrefix("第\(digit)公共教学楼") {
                return "\(digit)公教" + text.dropFirst("第\(digit)公共教学楼".count)
            }
            if text.hasPrefix("第\(digit)教学楼") {
                return "\(digit)教" + text.dropFirst("第\(digit)教学楼".count)
            }
            // 兜底：阿拉伯数字写法「第2公共教学楼」
            if index < 9 {
                let arabic = "第\(index + 1)公共教学楼"
                if text == arabic { return "\(digit)公教" }
                if text.hasPrefix(arabic) {
                    return "\(digit)公教" + text.dropFirst(arabic.count)
                }
            }
        }
        // 没有序号但带「公共教学楼」：把所有「公共教学楼」换成「公教」
        if text.contains("公共教学楼") {
            return text.replacingOccurrences(of: "公共教学楼", with: "公教")
        }
        return text
    }

    static func parse(_ raw: String) -> Parts {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Parts(building: "", room: "") }

        let chars = Array(text)
        guard let last = chars.last, last.isNumber else {
            return Parts(building: "", room: text)
        }

        // 末尾必须是数字，往前吞掉「数字 - 数字 - 数字」这种多段房号
        var start = chars.count
        while start > 0, chars[start - 1].isNumber { start -= 1 }
        while start >= 2, isSeparator(chars[start - 1]), chars[start - 2].isNumber {
            start -= 2
            while start > 0, chars[start - 1].isNumber { start -= 1 }
        }
        // 允许房号前面带楼栋字母：A-506 / B101
        if start >= 2, isSeparator(chars[start - 1]), isLetter(chars[start - 2]) {
            start -= 2
        } else if start >= 1, isLetter(chars[start - 1]) {
            start -= 1
        }

        let room = String(chars[start...]).trimmingCharacters(in: .whitespaces)
        let building = String(chars[..<start]).trimmingCharacters(in: .whitespaces)
        // 房号太长（比如整串是「2024级实验班」）就不拆，避免把正常地点切断
        guard !room.isEmpty, room.count <= 12 else {
            return Parts(building: "", room: text)
        }
        // 楼名换成简称：格子里放得下，而且是学生自己叫的名字
        return Parts(building: abbreviate(building), room: room)
    }

    private static func isSeparator(_ c: Character) -> Bool {
        c == "-" || c == "－" || c == "—" || c == "–" || c == "#"
    }

    private static func isLetter(_ c: Character) -> Bool {
        c.isASCII && c.isLetter
    }
}

/// 顶部周条的一格。
struct TimetableWeekChip: Identifiable, Equatable {
    let week: Int
    /// 这一周 5 个时段各自有课的星期集合（1=周一 … 7=周日）
    let slots: [Set<Int>]
    /// 是不是「当前周」
    let isCurrent: Bool

    var id: Int { week }
}

/// 周条上「一天里的 5 个时段」。
///
/// 参照 XDYOU：不是「一天一个点」，而是把一天切成 5 段（1-2 节 / 3-4 节 /
/// 5-6 节 / 7-8 节 / 9 节及以后），这样周条能同时表达「哪天有课」和
/// 「那天是上午还是晚上有课」。
enum TimetableSlot {
    static let count = 5

    /// 节次 → 时段下标（0…4）
    static func slot(ofPeriod period: Int) -> Int {
        let p = max(period, 1)
        return min((p - 1) / 2, count - 1)
    }

    /// 时段 → 该时段最后一节（用来判断「这段过没过」）
    static func lastPeriod(ofSlot slot: Int) -> Int {
        min((max(slot, 0) + 1) * 2, 10)
    }
}

enum WeekStrip {

    /// 把一天的课摊到 5 个时段上
    static func slots(_ courses: [CourseBlock]) -> [Set<Int>] {
        var result = Array(repeating: Set<Int>(), count: TimetableSlot.count)
        for course in courses {
            guard (1...7).contains(course.dayOfWeek) else { continue }
            let first = TimetableSlot.slot(ofPeriod: course.startPeriod)
            let last = TimetableSlot.slot(ofPeriod: course.endPeriod)
            for slot in min(first, last)...max(first, last) {
                result[slot].insert(course.dayOfWeek)
            }
        }
        return result
    }

    /// 这一周有课的星期集合（1=周一 … 7=周日）
    static func busyDays(_ courses: [CourseBlock]) -> Set<Int> {
        Set(courses.map(\.dayOfWeek).filter { (1...7).contains($0) })
    }

    /// 周条数据。
    /// - Parameter coursesByWeek: 第 N 周 → 该周显示的课（已按周过滤）
    static func build(
        coursesByWeek: [Int: [CourseBlock]],
        weekCount: Int,
        currentWeek: Int
    ) -> [TimetableWeekChip] {
        guard weekCount > 0 else { return [] }
        return (1...weekCount).map { week in
            TimetableWeekChip(
                week: week,
                slots: slots(coursesByWeek[week] ?? []),
                isCurrent: week == currentWeek
            )
        }
    }

    /// 这个点代表的那节课是不是已经过去了。
    ///
    /// 只有「当前周」才需要按时间细算；过去的周整体都算过去，将来的周都不算。
    static func isPast(
        week: Int,
        day: Int,
        slot: Int,
        currentWeek: Int,
        today: Int,
        nowMinutes: Int,
        periodTimes: [PeriodTime]
    ) -> Bool {
        guard currentWeek > 0, week <= currentWeek else { return false }
        if week < currentWeek { return true }
        if day < today { return true }
        if day > today { return false }
        let last = TimetableSlot.lastPeriod(ofSlot: slot)
        guard let time = periodTimes.first(where: { $0.period == last }),
              let end = TimetableNow.minutes(of: time.endText) else { return false }
        return nowMinutes >= end
    }
}

/// 「现在」在网格里的位置。
///
/// 节次时间不是等分的（课间有空隙），所以不能按「当前分钟 / 一天」线性映射，
/// 而是逐节判断：落在某节之内按该节的起止插值，落在课间就停在两节的分界线上。
enum TimetableNow {

    /// "08:20" → 500
    static func minutes(of text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// 当前时刻相对网格顶部的 y。不在任何一节的时间范围内时返回 nil。
    static func y(
        now: Date,
        periodTimes: [PeriodTime],
        rows: Int,
        cellHeight: CGFloat,
        calendar: Calendar = .current
    ) -> CGFloat? {
        let times = periodTimes
            .filter { (1...max(rows, 1)).contains($0.period) }
            .sorted { $0.period < $1.period }
        guard let first = times.first, let last = times.last,
              let firstStart = minutes(of: first.startText),
              let lastEnd = minutes(of: last.endText) else { return nil }

        let t = minutes(of: now, calendar: calendar)
        guard t >= firstStart, t <= lastEnd else { return nil }

        for (index, time) in times.enumerated() {
            guard let start = minutes(of: time.startText),
                  let end = minutes(of: time.endText) else { continue }
            let top = CGFloat(time.period - 1) * cellHeight
            if t >= start, t <= end {
                let span = max(end - start, 1)
                let fraction = CGFloat(t - start) / CGFloat(span)
                return top + fraction * cellHeight
            }
            // 课间：贴在两节之间的分界线上
            if t > end, index + 1 < times.count,
               let nextStart = minutes(of: times[index + 1].startText), t < nextStart {
                return top + cellHeight
            }
        }
        return nil
    }

    /// 这门课今天是不是已经上完了（只对「今天」那一列有意义）。
    /// 上完的课压暗一点，视线自然落在还没上的课上。
    static func hasEnded(
        _ course: CourseBlock,
        now: Date,
        periodTimes: [PeriodTime],
        calendar: Calendar = .current
    ) -> Bool {
        guard WeekdayIndex.mondayBased(from: now, calendar: calendar) == course.dayOfWeek else {
            return false
        }
        guard let time = periodTimes.first(where: { $0.period == course.endPeriod }),
              let end = minutes(of: time.endText) else { return false }
        return minutes(of: now, calendar: calendar) > end
    }
}
