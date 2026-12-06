import CoreGraphics
import Foundation

/// 课表网格的几何计算（纯函数，可单元测试）。
///
/// 为什么要单独抽出来：真机上出现过「表头与课程错位、节次列跑到中间、
/// 课程块互相压住」的问题，而旧实现是在 ZStack 里混用
/// 「按内容撑开的 HStack」和「offset 定位」—— 两者叠加后坐标系取决于
/// 最宽的子视图，很容易在真机（不同宽度/动态字体）上错位。
/// 现在所有位置都由这里算出确定的矩形，视图只负责画。
struct TimetableLayout: Equatable {
    /// 整个课表可用区域（不含滚动条）
    var size: CGSize
    /// 显示几天（5 或 7）
    var days: Int
    /// 显示几节
    var rows: Int
    var headerHeight: CGFloat
    var cellHeight: CGFloat
    /// 左侧节次列宽度
    var timeColumnWidth: CGFloat
    /// 课程块之间的间距
    var gutter: CGFloat = 2

    var safeDays: Int { max(days, 1) }
    var safeRows: Int { max(rows, 1) }

    /// 每天列的宽度（扣除左侧节次列后均分）
    var dayWidth: CGFloat {
        let usable = size.width - timeColumnWidth - gutter
        return max(usable / CGFloat(safeDays), 1)
    }

    var gridHeight: CGFloat { CGFloat(safeRows) * cellHeight }
    var totalHeight: CGFloat { headerHeight + gridHeight }

    // MARK: - 定位

    /// 第 `day` 天（1 起）列左边缘的 x
    func x(forDay day: Int) -> CGFloat {
        timeColumnWidth + CGFloat(day - 1) * dayWidth
    }

    /// 第 `period` 节（1 起）行上边缘的 y
    func y(forPeriod period: Int) -> CGFloat {
        headerHeight + CGFloat(period - 1) * cellHeight
    }

    func columnRect(day: Int) -> CGRect {
        CGRect(x: x(forDay: day), y: headerHeight, width: dayWidth, height: gridHeight)
    }

    func rowRect(period: Int) -> CGRect {
        CGRect(x: timeColumnWidth, y: y(forPeriod: period), width: dayWidth * CGFloat(safeDays),
               height: cellHeight)
    }

    /// 把越界的行号夹进可见范围。返回 nil 表示这门课完全落在可视区域外。
    func clampedPeriods(start: Int, end: Int) -> (start: Int, end: Int)? {
        let lower = 1
        let upper = safeRows
        let s = max(start, lower)
        let e = min(max(end, start), upper)
        guard s <= upper, e >= lower, s <= e else { return nil }
        return (s, e)
    }

    /// 课程块矩形。`lane` / `laneCount` 用于同一天内部重叠时分列。
    func rect(
        for course: CourseBlock, lane: Int, laneCount: Int
    ) -> CGRect? {
        guard (1...safeDays).contains(course.dayOfWeek) else { return nil }
        guard let periods = clampedPeriods(
            start: course.startPeriod, end: course.endPeriod
        ) else { return nil }

        let lanes = max(laneCount, 1)
        let usable = dayWidth - gutter * CGFloat(lanes - 1) - gutter
        let laneWidth = max(usable / CGFloat(lanes), 1)
        let x = timeColumnWidth + CGFloat(course.dayOfWeek - 1) * dayWidth
            + gutter + CGFloat(lane) * (laneWidth + gutter)
        let y = headerHeight + CGFloat(periods.start - 1) * cellHeight + gutter / 2
        let height = CGFloat(periods.end - periods.start + 1) * cellHeight - gutter
        return CGRect(x: x, y: y, width: laneWidth, height: max(height, 1))
    }
}

/// 同一格里有多门课时，把它们横向排开而不是叠在一起。
struct CourseLane: Equatable {
    var course: CourseBlock
    var lane: Int
    var laneCount: Int

    static func == (lhs: CourseLane, rhs: CourseLane) -> Bool {
        lhs.course.stableKey == rhs.course.stableKey
            && lhs.lane == rhs.lane && lhs.laneCount == rhs.laneCount
    }
}

enum TimetableLanes {

    /// 计算每门课落在第几分列、该格共分几列。
    ///
    /// 规则：
    ///  · 只处理可见天；天数/节次越界的先夹取，完全不可见的丢弃；
    ///  · 同一天的课按开始节次排序，**时间上重叠（含相邻接壤）的归为一簇**，
    ///    簇内用贪心分配分列：能放进已有分列就复用，否则新开一列；
    ///  · 每门课的 `laneCount` = 所在簇用掉的分列总数，
    ///    这样同一簇内的块宽度一致、不会一半宽一半窄。
    static func resolve(
        _ courses: [CourseBlock], days: Int, rows: Int
    ) -> [CourseLane] {
        let safeDays = max(days, 1)
        let safeRows = max(rows, 1)

        struct Item {
            var course: CourseBlock
            var start: Int
            var end: Int
        }

        var byDay: [Int: [Item]] = [:]
        for course in courses {
            guard (1...safeDays).contains(course.dayOfWeek) else { continue }
            let start = max(course.startPeriod, 1)
            let end = min(max(course.endPeriod, start), safeRows)
            guard start <= safeRows, end >= 1 else { continue }
            byDay[course.dayOfWeek, default: []].append(
                Item(course: course, start: start, end: end)
            )
        }

        var result: [CourseLane] = []
        for (_, items) in byDay.sorted(by: { $0.key < $1.key }) {
            let sorted = items.sorted {
                if $0.start != $1.start { return $0.start < $1.start }
                if $0.end != $1.end { return $0.end < $1.end }
                return $0.course.stableKey < $1.course.stableKey
            }

            var clusterStart = 0
            while clusterStart < sorted.count {
                // 找出一个「互相连在一起」的簇
                var clusterEnd = sorted[clusterStart].start
                var clusterMembers = 0
                while clusterStart + clusterMembers < sorted.count,
                      sorted[clusterStart + clusterMembers].start <= clusterEnd {
                    let item = sorted[clusterStart + clusterMembers]
                    clusterEnd = max(clusterEnd, item.end)
                    clusterMembers += 1
                }

                let cluster = Array(sorted[clusterStart..<(clusterStart + clusterMembers)])
                var laneEnds: [Int] = []      // 每个分列当前占用到第几节
                var assignments: [(Item, Int)] = []
                for item in cluster {
                    if let reuse = laneEnds.firstIndex(where: { $0 < item.start }) {
                        laneEnds[reuse] = item.end
                        assignments.append((item, reuse))
                    } else {
                        laneEnds.append(item.end)
                        assignments.append((item, laneEnds.count - 1))
                    }
                }

                let laneCount = laneEnds.count
                for (item, lane) in assignments {
                    result.append(
                        CourseLane(course: item.course, lane: lane, laneCount: laneCount)
                    )
                }
                clusterStart += clusterMembers
            }
        }
        return result
    }
}
