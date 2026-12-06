import SwiftUI

struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedCourse: CourseBlock?
    /// 最近一次同步检测到的课表异动（顶部横幅用）
    @State private var changeSection: CourseChangeSummary.Section?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                weekHeader

                if let banner = model.termPhase.bannerText {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                        Text(banner).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                }

                if let section = changeSection,
                   CourseChangeSummary.isFresh(section.latestDetectedAt) {
                    CourseChangeBanner(section: section)
                }

                if model.currentCourses.isEmpty {
                    ScrollView {
                        ContentUnavailableView(
                            "本周没有课程",
                            systemImage: "calendar",
                            description: Text("下拉或点右上角重新同步")
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    }
                    .refreshable { await model.syncAwaiting() }
                } else {
                    ScrollView {
                        TimetableGrid(
                            courses: model.currentCourses,
                            days: model.visibleDays,
                            rows: model.periodRows,
                            periodTimes: model.periodTimes,
                            onSelect: { selectedCourse = $0 },
                            highlightDay: todayColumn,
                            dayMarks: dayMarks
                        )
                        .padding(.horizontal, 8)
                        .padding(.bottom, 24)
                    }
                    .refreshable { await model.syncAwaiting() }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(course: course)
                    .environment(model)
            }
            .task {
                // 节假日按年缓存，这里只是首次进页面触发一次；没有网络时用缓存/空表
                if model.holidays.isEmpty {
                    await model.loadHolidays()
                }
                reloadChanges()
            }
            .onChange(of: model.phase) { _, phase in
                // 同步结束后刷新横幅：异动是同步时写进 CourseChangeStore 的
                if case .syncing = phase { return }
                reloadChanges()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.startSync(captcha: nil)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isSyncing)
                }
            }
        }
    }

    private func reloadChanges() {
        changeSection = CourseChangeSummary.section(from: CourseChangeStore().load())
    }

    private var isSyncing: Bool {
        if case .syncing = model.phase { return true }
        return false
    }

    /// 今天的列号；只有「正在看的确实是本周」时才高亮，翻到别的周就不该标今天
    private var todayColumn: Int? {
        let current = EffectiveCourses.currentWeek(model.settings)
        guard current > 0, model.week == current else { return nil }
        return WeekdayIndex.mondayBased()
    }

    /// 表头节假日标注：法定假日与调休补班分别受两个开关控制
    private var dayMarks: [Int: HolidayMarks.Mark] {
        HolidayMarks.marksForWeek(
            week: model.week,
            days: model.visibleDays,
            termStartEpochDay: model.settings.termStartEpochDay,
            holidays: model.holidays,
            hidden: Set(model.settings.holidayHidden),
            showHoliday: model.settings.holidayMark,
            showRest: model.settings.holidayRestMark
        )
    }

    private var title: String {
        if case .syncing(let line) = model.phase { return line }
        return "第 \(model.week) 周"
    }

    private var weekHeader: some View {
        HStack(spacing: 12) {
            Button {
                model.stepWeek(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(model.week <= 1)

            Text("第 \(model.week) / \(model.weekCount) 周")
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .frame(minWidth: 120)

            Button {
                model.stepWeek(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(model.week >= model.weekCount)

            Spacer()

            if isSyncing {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

// MARK: - 课表网格

/// 用绝对定位画课表：一天一列，一节课一行，跨节次的课按高度撑开。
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
            let dayWidth = max((geometry.size.width - timeColumnWidth) / CGFloat(max(days, 1)), 1)

            ZStack(alignment: .topLeading) {
                header(days: days, dayWidth: dayWidth)
                gridBackground(days: days, dayWidth: dayWidth)

                // 今天那一列淡色底：一眼看出今天在哪
                if let highlightDay, highlightDay <= days {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.07))
                        .frame(width: dayWidth, height: CGFloat(rows) * cellHeight)
                        .offset(
                            x: timeColumnWidth + CGFloat(highlightDay - 1) * dayWidth,
                            y: headerHeight
                        )
                        .allowsHitTesting(false)
                }

                timeLabels

                ForEach(Array(courses.enumerated()), id: \.offset) { _, course in
                    if course.dayOfWeek <= days {
                        courseCell(course, dayWidth: dayWidth)
                    }
                }
            }
        }
        .frame(height: headerHeight + CGFloat(rows) * cellHeight)
    }

    // MARK: 子视图

    private func header(days: Int, dayWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: timeColumnWidth, height: headerHeight)
            ForEach(1...max(days, 1), id: \.self) { day in
                let isToday = highlightDay == day
                let mark = dayMarks[day]
                VStack(spacing: 0) {
                    Text(isToday ? "今天" : Self.weekdaySymbol(day))
                        .font(.caption2)
                        .fontWeight(isToday ? .semibold : .regular)
                        .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
                    if let mark {
                        // 法定放假用红、调休上班用琥珀 —— 与上游配色一致
                        Text(mark.name)
                            .font(.system(size: 8))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .foregroundStyle(mark.off ? Color(red: 0.89, green: 0.28, blue: 0.24)
                                                      : Color(red: 0.88, green: 0.54, blue: 0.18))
                    }
                }
                .frame(width: dayWidth, height: headerHeight)
            }
        }
    }

    private func gridBackground(days: Int, dayWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<max(rows, 1), id: \.self) { _ in
                HStack(spacing: 0) {
                    Color.clear.frame(width: timeColumnWidth)
                    ForEach(0..<max(days, 1), id: \.self) { _ in
                        Rectangle()
                            .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.5)
                            .frame(width: dayWidth, height: cellHeight)
                    }
                }
            }
        }
        .offset(y: headerHeight)
    }

    private var timeLabels: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: headerHeight)
            ForEach(0..<max(rows, 1), id: \.self) { row in
                let period = row + 1
                let time = periodTimes.first { $0.period == period }
                VStack(spacing: 1) {
                    Text("\(period)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    if let time {
                        Text(time.startText)
                            .font(.system(size: 8))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: timeColumnWidth, height: cellHeight)
            }
        }
    }

    private func courseCell(_ course: CourseBlock, dayWidth: CGFloat) -> some View {
        let span = max(course.endPeriod - course.startPeriod + 1, 1)
        return VStack(alignment: .leading, spacing: 2) {
            Text(course.name)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if span >= 2, !course.place.isEmpty {
                Text(course.place)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .opacity(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(
            width: max(dayWidth - 4, 1),
            height: CGFloat(span) * cellHeight - 4,
            alignment: .topLeading
        )
        .background(CoursePalette.color(for: course.name).opacity(0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(CoursePalette.color(for: course.name).opacity(0.55), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onTapGesture { onSelect?(course) }
        .offset(
            x: timeColumnWidth + CGFloat(course.dayOfWeek - 1) * dayWidth + 2,
            y: headerHeight + CGFloat(course.startPeriod - 1) * cellHeight + 2
        )
    }

    // MARK: 工具

    static func weekdaySymbol(_ day: Int) -> String {
        let names = ["一", "二", "三", "四", "五", "六", "日"]
        guard (1...7).contains(day) else { return "?" }
        return names[day - 1]
    }


}

#Preview {
    TimetableGrid(
        courses: [],
        days: 5,
        rows: 8,
        periodTimes: defaultPeriodTimes()
    )
}
