import SwiftUI

/// 课表网格。
///
/// 所有位置都来自 `TimetableLayout`（纯函数、有单元测试），
/// 这里**只用显式 offset 放置**，不再用「HStack 撑开 + offset」混写 ——
/// 那种写法在真机上出现过表头与课程错位、节次列跑到中间的问题。
///
/// 视觉上参考 XDYOU（traintime_pda）的日程表，三件事让它「一眼能看懂」：
///  1. 表头有两行：周几 + 具体日号，今天用实心圆包住；
///  2. 课程块里教室单独一行、始终显示（不是只在跨两节时才显示）；
///  3. 有一条「现在」红线，并把它上面（已经上完）的课压暗。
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
    /// 表头日期（选中那一周每天的日号）。为空时退化成只有「一二三…」的窄表头。
    var weekDays: [TimetableDay] = []
    /// 左上角的月份标签，如「12月」
    var monthText: String?
    /// 传值时才画「现在」这条线（只在看当前周时传）
    var now: Date?

    private let cellHeight: CGFloat = 68
    private let timeColumnWidth: CGFloat = 34

    private var headerHeight: CGFloat {
        let base: CGFloat = weekDays.isEmpty ? 26 : 40
        return dayMarks.isEmpty ? base : base + 10
    }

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
            let nowY = now.flatMap {
                TimetableNow.y(
                    now: $0, periodTimes: periodTimes, rows: rows, cellHeight: cellHeight
                )
            }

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
                        courseCell(lane.course, rect: rect, ended: ended(lane.course))
                    }
                }

                if let now, let nowY {
                    nowLine(layout, offset: nowY, at: now)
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

    /// 今天已经上完的课（只对今天那一列有意义）
    private func ended(_ course: CourseBlock) -> Bool {
        guard let now else { return false }
        return TimetableNow.hasEnded(course, now: now, periodTimes: periodTimes)
    }

    /// 地点里带数字才当门牌号加 `@`（「@A-506」），
    /// 场馆名（「祥云运动场」）直接原样写。
    private func roomLabel(_ room: String) -> String {
        room.contains(where: \.isNumber) ? "@\(room)" : room
    }

    // MARK: - 表头

    private func headerCells(_ layout: TimetableLayout) -> some View {
        ZStack(alignment: .topLeading) {
            if let monthText {
                Text(monthText)
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
                    .frame(width: layout.timeColumnWidth, height: layout.headerHeight)
                    .offset(x: 0, y: 0)
            }

            ForEach(1...max(days, 1), id: \.self) { day in
                let isToday = highlightDay == day
                let mark = dayMarks[day]
                let info = weekDays.first { $0.day == day }
                VStack(spacing: 1) {
                    Text(info?.weekdayText ?? (isToday ? "今天" : Self.weekdaySymbol(day)))
                        .font(.system(size: 10))
                        .fontWeight(isToday ? .semibold : .regular)
                        .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
                    if let info {
                        dateBadge(info)
                    }
                    if let mark {
                        Text(mark.name)
                            .font(.system(size: 7.5))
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
    }

    private func dateBadge(_ info: TimetableDay) -> some View {
        ZStack {
            Circle()
                .fill(info.isToday ? Color.accentColor : Color.clear)
                .frame(width: 19, height: 19)
            Text(info.dateText)
                .font(.system(size: 10, weight: info.isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(info.isToday ? Color.white : Color.primary)
        }
        .frame(width: 19, height: 19)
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
            // 节次号在上，开始与结束时间各一行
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

    private func courseCell(_ course: CourseBlock, rect: CGRect, ended: Bool) -> some View {
        let color = CoursePalette.color(for: course.name)
        let place = PlaceText.parse(course.place)
        // 一节课占几格决定字能写多大、能写几行：两节连堂别浪费下面那格
        let span = max(rect.height / cellHeight, 1)
        let nameFont: CGFloat = span >= 1.9 ? 12.5 : (span >= 1.45 ? 11.5 : 10.5)
        let nameLines = span >= 1.9 ? 5 : (span >= 1.45 ? 3 : 2)
        let roomFont: CGFloat = span >= 1.9 ? 11.5 : 10.5
        return VStack(alignment: .leading, spacing: 1.5) {
            Text(course.name)
                .font(.system(size: nameFont, weight: .semibold))
                .lineLimit(nameLines)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
            if !place.room.isEmpty {
                // 房间号单独一行、字号比课程名小一点但比楼名大，保证一眼能读到。
                // 场馆（祥云运动场、体育馆）不是门牌号，不加 @ 前缀。
                Text(roomLabel(place.room))
                    .font(.system(size: roomFont, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(0.95)
            }
            if !place.building.isEmpty {
                Text(place.building)
                    .font(.system(size: span >= 1.9 ? 10 : 9, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .background(color.opacity(0.20))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(color.opacity(0.6), lineWidth: 0.9)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .opacity(ended ? 0.45 : 1)
        .contentShape(Rectangle())
        .onTapGesture { onSelect?(course) }
        .offset(x: rect.minX, y: rect.minY)
    }

    // MARK: - 现在

    private func nowLine(_ layout: TimetableLayout, offset: CGFloat, at now: Date) -> some View {
        let color = Color(red: 0.93, green: 0.34, blue: 0.30)
        let y = layout.headerHeight + offset
        let width = max(layout.size.width - layout.timeColumnWidth, 1)
        let hour = Calendar.current.component(.hour, from: now)
        let minute = Calendar.current.component(.minute, from: now)
        let clock = (hour < 10 ? "0\(hour)" : "\(hour)") + ":" + (minute < 10 ? "0\(minute)" : "\(minute)")
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(color)
                .frame(width: width, height: 1.5)
                .offset(x: layout.timeColumnWidth, y: y)
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
                .offset(x: layout.timeColumnWidth - 2.5, y: y - 1.75)
            Text(clock)
                .font(.system(size: 8, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color)
                )
                .offset(x: 0, y: y - 14)
            // 供课表页 scrollTo 用的锚点（零尺寸，不参与绘制）
            Color.clear
                .frame(width: 1, height: 1)
                .offset(x: 0, y: y)
                .id(Self.nowAnchor)
        }
        .allowsHitTesting(false)
    }

    /// 滚动到「现在」用的锚点 id
    static let nowAnchor = "timetable-now"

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
