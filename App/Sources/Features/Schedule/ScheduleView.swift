import Combine
import SwiftUI

struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedCourse: CourseBlock?
    /// 最近一次同步检测到的课表异动（顶部横幅用）
    @State private var changeSection: CourseChangeSummary.Section?
    /// 每一周有课的星期集合（周条上的小点）
    @State private var weekBusy: [Int: Set<Int>] = [:]
    /// 每分钟推一次，用于「现在」红线和已上完课程的压暗
    @State private var nowTick = Date()
    /// 「现在」只自动滚一次，避免用户自己滚动后被拽回去
    @State private var didAutoScroll = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                weekStrip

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

                ScrollViewReader { proxy in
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
                                dayMarks: dayMarks,
                                weekDays: weekDays,
                                monthText: monthText,
                                now: nowForGrid
                            )
                            .padding(.horizontal, 6)
                            .padding(.bottom, 24)
                        }
                        .refreshable { await model.syncAwaiting() }
                        .onAppear { autoScroll(proxy) }
                        .onChange(of: model.week) { _, _ in
                            didAutoScroll = false
                            autoScroll(proxy)
                        }
                    }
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
                rebuildWeekBusy()
                reloadChanges()
            }
            .onChange(of: model.phase) { _, phase in
                // 同步结束后刷新横幅：异动是同步时写进 CourseChangeStore 的
                if case .syncing = phase { return }
                rebuildWeekBusy()
                reloadChanges()
            }
            .onChange(of: model.weekCount) { _, _ in rebuildWeekBusy() }
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { tick in
                nowTick = tick
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if backToCurrentVisible {
                        Button {
                            model.setWeek(currentWeekNo)
                        } label: {
                            Text("本周").font(.footnote)
                        }
                    }
                }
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

    // MARK: - 周条

    /// 顶部周条：横向滚动的「第 N 周」+ 一周七个小点（有课的点亮）。
    ///
    /// 原来只有「← 第 15 / 19 周 →」，得一下一下点才能知道哪几周忙；
    /// 现在整学期的分布一眼可见，点哪周跳哪周。
    private var weekStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(chips) { chip in
                        weekChip(chip).id(chip.week)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
            }
            .onAppear { proxy.scrollTo(model.week, anchor: .center) }
            .onChange(of: model.week) { _, week in
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(week, anchor: .center)
                }
            }
        }
    }

    private func weekChip(_ chip: TimetableWeekChip) -> some View {
        let selected = chip.week == model.week
        return VStack(spacing: 5) {
            Text("第\(chip.week)周")
                .font(.system(size: 10, weight: selected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
            HStack(spacing: 2.5) {
                ForEach(1...7, id: \.self) { day in
                    Circle()
                        .fill(dotColor(chip, day: day))
                        .frame(width: 3.5, height: 3.5)
                        .overlay {
                            // 当前周的今天再套一个圈
                            if chip.isCurrent, day == todayWeekday {
                                Circle()
                                    .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 0.8)
                                    .padding(-1.6)
                            }
                        }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    selected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture { model.setWeek(chip.week) }
    }

    private func dotColor(_ chip: TimetableWeekChip, day: Int) -> Color {
        chip.busyDays.contains(day)
            ? Color.accentColor.opacity(chip.isCurrent ? 1 : 0.75)
            : Color.secondary.opacity(0.22)
    }

    // MARK: - 数据

    private var chips: [TimetableWeekChip] {
        let count = max(model.weekCount, 1)
        return (1...count).map { week in
            TimetableWeekChip(
                week: week,
                busyDays: weekBusy[week] ?? [],
                isCurrent: week == currentWeekNo
            )
        }
    }

    private func rebuildWeekBusy() {
        guard model.schedule != nil else {
            weekBusy = [:]
            return
        }
        var result: [Int: Set<Int>] = [:]
        for week in 1...max(model.weekCount, 1) {
            result[week] = WeekStrip.busyDays(model.courses(forWeek: week))
        }
        weekBusy = result
    }

    private func reloadChanges() {
        changeSection = CourseChangeSummary.section(from: CourseChangeStore().load())
    }

    private var isSyncing: Bool {
        if case .syncing = model.phase { return true }
        return false
    }

    /// 学期第 1 周的周一（用于表头日期）。取不到时表头退化成「一二三…」
    private var termStartEpochDay: Int64 {
        EffectiveCourses.effectiveStart(model.settings, term: model.scheduleTerm).epochDay
    }

    private var weekDays: [TimetableDay] {
        WeekDates.days(
            week: model.week,
            termStartEpochDay: termStartEpochDay,
            count: model.visibleDays,
            now: nowTick
        )
    }

    private var monthText: String? {
        WeekDates.monthText(week: model.week, termStartEpochDay: termStartEpochDay)
    }

    /// 当前周次（与学期阶段同一套判定）
    private var currentWeekNo: Int {
        EffectiveCourses.currentWeek(model.settings, term: model.scheduleTerm)
    }

    private var todayWeekday: Int { WeekdayIndex.mondayBased() }

    private var backToCurrentVisible: Bool {
        currentWeekNo > 0 && model.week != currentWeekNo
    }

    /// 只有「正在看的确实是本周」时才画现在红线和压暗已上完的课
    private var nowForGrid: Date? {
        guard currentWeekNo > 0, model.week == currentWeekNo else { return nil }
        return nowTick
    }

    /// 今天的列号；只有「正在看的确实是本周」时才高亮，翻到别的周就不该标今天
    private var todayColumn: Int? {
        guard currentWeekNo > 0, model.week == currentWeekNo else { return nil }
        return todayWeekday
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

    /// 首次进页面（或换周）时把「现在」滚到屏幕中间
    private func autoScroll(_ proxy: ScrollViewProxy) {
        guard nowForGrid != nil, !didAutoScroll else { return }
        didAutoScroll = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            proxy.scrollTo(TimetableGrid.nowAnchor, anchor: .center)
        }
    }
}
