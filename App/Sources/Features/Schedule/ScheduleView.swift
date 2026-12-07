import Combine
import SwiftUI

struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedCourse: CourseBlock?
    /// 最近一次同步检测到的课表异动（顶部横幅用）
    @State private var changeSection: CourseChangeSummary.Section?
    /// 每一周、每个时段有课的星期（周条上的点阵）
    @State private var weekSlots: [Int: [Set<Int>]] = [:]
    /// 每分钟推一次，用于「现在」红线和已上完课程的压暗
    @State private var nowTick = Date()
    /// 「现在」只自动滚一次，避免用户自己滚动后被拽回去
    @State private var didAutoScroll = false
    /// 右上角「更多」里能打开的设置页
    @State private var settingsSheet: SettingsSheet?

    /// 「更多」菜单里可以弹出的设置页
    private enum SettingsSheet: String, Identifiable {
        case periodTimes
        case termStart
        case termWeeks
        case customCourse
        case hiddenCourses
        case busyBlocks

        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header

                weekStrip

                if let line = syncLine {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(line).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                }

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
                                description: Text("点右上角重新同步")
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                        }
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
                        .onAppear { autoScroll(proxy) }
                        .onChange(of: model.week) { _, _ in
                            didAutoScroll = false
                            autoScroll(proxy)
                        }
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(course: course)
                    .environment(model)
            }
            .task {
                // 节假日按年缓存，这里只是首次进页面触发一次；没有网络时用缓存/空表
                if model.holidays.isEmpty {
                    await model.loadHolidays()
                }
                rebuildWeekSlots()
                reloadChanges()
            }
            .onChange(of: model.phase) { _, phase in
                // 同步结束后刷新横幅：异动是同步时写进 CourseChangeStore 的
                if case .syncing = phase { return }
                rebuildWeekSlots()
                reloadChanges()
            }
            .onChange(of: model.weekCount) { _, _ in rebuildWeekSlots() }
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { tick in
                nowTick = tick
            }
        }
    }

    /// 标题与右侧两个按钮同一行：标题上移与按钮平齐
    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("日程表")
                .font(.system(size: 34, weight: .bold))

            Spacer(minLength: 8)

            if backToCurrentVisible {
                Button {
                    model.setWeek(currentWeekNo)
                } label: {
                    Text("本周").font(.footnote)
                }
                .buttonStyle(.borderless)
            }

            Button {
                model.startSync(captcha: nil)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .disabled(isSyncing)
            .accessibilityLabel("刷新日程表")

            Menu {
                settingsMenu
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 2)
        .sheet(item: $settingsSheet) { which in
            NavigationStack {
                switch which {
                case .periodTimes:
                    PeriodTimesEditorView()
                case .termStart:
                    TermStartView()
                case .termWeeks:
                    TermWeeksEditor()
                case .customCourse:
                    CustomCourseEditorView()
                case .hiddenCourses:
                    HiddenCoursesView()
                case .busyBlocks:
                    BusyBlocksView()
                }
            }
            .environment(model)
        }
    }

    /// 「更多」下拉菜单：课表设置与课程显示都收在这里，不再散在「我的」里
    @ViewBuilder
    private var settingsMenu: some View {
        Section("课表") {
            Button {
                settingsSheet = .customCourse
            } label: {
                Label("添加自定义课程", systemImage: "plus.circle")
            }
            Toggle("显示周末", isOn: settingsBinding(\.showWeekend))
            Button {
                settingsSheet = .termWeeks
            } label: {
                Label("学期总周数（\(model.settings.termWeeks) 周）", systemImage: "calendar.badge.clock")
            }
            Button {
                settingsSheet = .periodTimes
            } label: {
                Label("作息时间（\(model.settings.periodTimes().count) 节）", systemImage: "clock")
            }
            Button {
                settingsSheet = .termStart
            } label: {
                Label("学期起始日（\(termStartShortText)）", systemImage: "calendar")
            }
        }

        Section("标注") {
            Toggle("法定节假日", isOn: settingsBinding(\.holidayMark))
            Toggle("调休补班", isOn: settingsBinding(\.holidayRestMark))
        }

        Section("课程显示") {
            Button {
                settingsSheet = .hiddenCourses
            } label: {
                Label("隐藏的课程（\(model.settings.hiddenCourses.count) 门）", systemImage: "eye.slash")
            }
            Button {
                settingsSheet = .busyBlocks
            } label: {
                Label("每周固定事务（\(model.settings.busyBlocks.count) 项）", systemImage: "square.grid.2x2")
            }
        }
    }

    /// 直接读写 AppSettings 某个字段，写入走 model.updateSettings 才会落盘并刷新界面
    private func settingsBinding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { newValue in
                model.updateSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private var termStartShortText: String {
        guard model.settings.termStartEpochDay > 0 else { return "按校历推算" }
        let formatter = DateFormatter()
        formatter.dateFormat = "M 月 d 日"
        return formatter.string(from: EpochDay.date(from: model.settings.termStartEpochDay))
    }

    // MARK: - 周条

    /// 顶部周条：横向滚动的「第 N 周」+ 一周 5 时段 × 每天的点阵。
    ///
    /// 原来只有「← 第 15 / 19 周 →」，得一下一下点才能知道哪几周忙；
    /// 现在整学期的分布一眼可见（亮=有课，暗=已上过，灰=没课），点哪周跳哪周。
    ///
    /// 一屏放四格：格宽按当前屏幕宽度算出来，不写死某台设备，
    /// 换成 iPad 或小屏机仍是「四格」这个比例。
    private var weekStrip: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 8
            let side: CGFloat = 12
            let perScreen: CGFloat = 4
            let chipWidth = max((geo.size.width - side * 2 - spacing * (perScreen - 1)) / perScreen, 62)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: spacing) {
                        ForEach(chips) { chip in
                            weekChip(chip, width: chipWidth).id(chip.week)
                        }
                    }
                    .padding(.horizontal, side)
                    .padding(.vertical, 6)
                }
                .onAppear { proxy.scrollTo(model.week, anchor: .center) }
                .onChange(of: model.week) { _, week in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        proxy.scrollTo(week, anchor: .center)
                    }
                }
            }
        }
        .frame(height: weekStripHeight)
    }

    /// 周条高度：标题 13pt + 点阵 5 行，给足余量不写死在某台机器上
    private var weekStripHeight: CGFloat { 84 }

    private func weekChip(_ chip: TimetableWeekChip, width: CGFloat) -> some View {
        let selected = chip.week == model.week
        let columns = max(model.visibleDays, 1)
        let gap: CGFloat = 3.5
        let inset: CGFloat = 9
        let dot = min(6.5, max((width - inset * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns), 4))
        return VStack(spacing: 6) {
            Text("第\(chip.week)周")
                .font(.system(size: 12.5, weight: chip.isCurrent ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .lineLimit(1)
            VStack(spacing: gap) {
                ForEach(0..<TimetableSlot.count, id: \.self) { slot in
                    HStack(spacing: gap) {
                        ForEach(1...columns, id: \.self) { day in
                            Circle()
                                .fill(Color.accentColor.opacity(dotAlpha(chip, day: day, slot: slot)))
                                .frame(width: dot, height: dot)
                        }
                    }
                }
            }
        }
        .frame(width: width)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.setWeek(chip.week) }
    }

    /// 点阵透明度：有课未上完 1.0 / 有课已上过 0.4 / 没课 0.2
    private func dotAlpha(_ chip: TimetableWeekChip, day: Int, slot: Int) -> Double {
        let occupied = chip.slots.indices.contains(slot) && chip.slots[slot].contains(day)
        guard occupied else { return 0.2 }
        let past = WeekStrip.isPast(
            week: chip.week, day: day, slot: slot,
            currentWeek: currentWeekNo, today: todayWeekday,
            nowMinutes: TimetableNow.minutes(of: nowTick),
            periodTimes: model.periodTimes
        )
        return past ? 0.4 : 1
    }

    // MARK: - 数据

    private var chips: [TimetableWeekChip] {
        let count = max(model.weekCount, 1)
        return (1...count).map { week in
            TimetableWeekChip(
                week: week,
                slots: weekSlots[week] ?? [],
                isCurrent: week == currentWeekNo
            )
        }
    }

    private func rebuildWeekSlots() {
        guard model.schedule != nil else {
            weekSlots = [:]
            return
        }
        var result: [Int: [Set<Int>]] = [:]
        for week in 1...max(model.weekCount, 1) {
            result[week] = WeekStrip.slots(model.courses(forWeek: week))
        }
        weekSlots = result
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

    /// 同步中的一行进度提示（大标题固定为「日程表」，进度就放到标题下面）
    private var syncLine: String? {
        if case .syncing(let line) = model.phase { return line }
        return nil
    }
    private func autoScroll(_ proxy: ScrollViewProxy) {
        guard nowForGrid != nil, !didAutoScroll else { return }
        didAutoScroll = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            proxy.scrollTo(TimetableGrid.nowAnchor, anchor: .center)
        }
    }
}

/// 学期总周数：只放一个 Stepper，菜单里不再铺一长串周数。
struct TermWeeksEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Stepper(
                value: Binding(
                    get: { model.settings.termWeeks },
                    set: { newValue in
                        model.updateSettings { $0.termWeeks = newValue }
                    }
                ),
                in: 4...30
            ) {
                LabeledContent("学期总周数", value: "\(model.settings.termWeeks) 周")
            }
        }
        .navigationTitle("学期总周数")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
    }
}

#Preview {
    NavigationStack { TermWeeksEditor() }
}
