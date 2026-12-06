import SwiftUI

/// 课表网格。
///
/// 所有位置都来自 `TimetableLayout`（纯函数、有单元测试），
/// 这里**只用显式 offset 放置**，不再用「HStack 撑开 + offset」混写 ——
/// 那种写法在真机上出现过表头与课程错位、节次列跑到中间的问题。
struct TimetableGrid: View {
    let courses: [CourseBlock]
    let days: Int
    let rows: Int
    let periodTimes: [PeriodTime]
    /// 点某一节课时回调（弹详情）
    var onSelect: ((CourseBlock) -> Void)?
    /// 需要高亮的列（1=周一 … 7=周日）。只在「看的就是本周」时传值。
    var highlightDay: Int?
    /// 表头的节假日标注（列 → 标记）
    var dayMarks: [Int: HolidayMarks.Mark] = [:]

    private let cellHeight: CGFloat = 64
    private let timeColumnWidth: CGFloat = 36
    private var headerHeight: CGFloat { dayMarks.isEmpty ? 26 : 34 }

    var body: some View {
        GeometryReader { geometry in
            let layout = TimetableLayout(
                size: geometry.size,
                days: days,
                rows: rows,
                headerHeight: headerHeight,
                cellHeight: cellHeight,
                timeColumnWidth: timeColumnWidth
            )
            let lanes = TimetableLanes.resolve(courses, days: days, rows: rows)

            ZStack(alignment: .topLeading) {
                headerCells(layout)
                gridLines(layout)
                if let highlightDay, (1...max(days, 1)).contains(highlightDay) {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.07))
                        .frame(width: layout.dayWidth, height: layout.gridHeight)
                        .offset(x: layout.x(forDay: highlightDay), y: layout.headerHeight)
                        .allowsHitTesting(false)
                }
                timeColumn(layout)

                ForEach(Array(lanes.enumerated()), id: \.offset) { _, lane in
                    if let rect = layout.rect(
                        for: lane.course, lane: lane.lane, laneCount: lane.laneCount
                    ) {
                        courseCell(lane.course, rect: rect)
                    }
                }
            }
            .frame(
                width: geometry.size.width,
                height: layout.totalHeight,
                alignment: .topLeading
            )
        }
        .frame(height: headerHeight + CGFloat(max(rows, 1)) * cellHeight)
    }

    // MARK: - 表头

    private func headerCells(_ layout: TimetableLayout) -> some View {
        ForEach(1...max(days, 1), id: \.self) { day in
            let isToday = highlightDay == day
            let mark = dayMarks[day]
            VStack(spacing: 0) {
                Text(isToday ? "今天" : Self.weekdaySymbol(day))
                    .font(.caption2)
                    .fontWeight(isToday ? .semibold : .regular)
                    .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
                if let mark {
                    Text(mark.name)
                        .font(.system(size: 8))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(
                            mark.off
                                ? Color(red: 0.89, green: 0.28, blue: 0.24)
                                : Color(red: 0.88, green: 0.54, blue: 0.18)
                        )
                }
            }
            .frame(width: layout.dayWidth, height: layout.headerHeight)
            .offset(x: layout.x(forDay: day), y: 0)
        }
    }

    // MARK: - 网格线

    private func gridLines(_ layout: TimetableLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<layout.safeRows, id: \.self) { row in
                ForEach(0..<layout.safeDays, id: \.self) { column in
                    Rectangle()
                        .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.5)
                        .frame(width: layout.dayWidth, height: layout.cellHeight)
                        .offset(
                            x: layout.timeColumnWidth + CGFloat(column) * layout.dayWidth,
                            y: layout.headerHeight + CGFloat(row) * layout.cellHeight
                        )
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - 左侧节次列

    private func timeColumn(_ layout: TimetableLayout) -> some View {
        ForEach(0..<layout.safeRows, id: \.self) { row in
            let period = row + 1
            let time = periodTimes.first { $0.period == period }
            // 与教务作息表一致的排法：节次号在上，开始与结束时间各一行
            VStack(spacing: 0) {
                Text("\(period)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                if let time {
                    Text(time.startText)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(time.endText)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: layout.timeColumnWidth, height: layout.cellHeight)
            .offset(x: 0, y: layout.y(forPeriod: period))
        }
    }

    // MARK: - 课程块

    private func courseCell(_ course: CourseBlock, rect: CGRect) -> some View {
        let span = max(course.endPeriod - course.startPeriod + 1, 1)
        let color = CoursePalette.color(for: course.name)
        return VStack(alignment: .leading, spacing: 2) {
            Text(course.name)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if span >= 2, !course.place.isEmpty {
                Text(course.place)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .opacity(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .background(color.opacity(0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(color.opacity(0.55), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { onSelect?(course) }
        .offset(x: rect.minX, y: rect.minY)
    }

    // MARK: - 工具

    static func weekdaySymbol(_ day: Int) -> String {
        let names = ["一", "二", "三", "四", "五", "六", "日"]
        guard (1...7).contains(day) else { return "?" }
        return names[day - 1]
    }
}

#Preview {
    TimetableGrid(
        courses: [],
        days: 7,
        rows: 10,
        periodTimes: defaultPeriodTimes()
    )
    .padding()
}
