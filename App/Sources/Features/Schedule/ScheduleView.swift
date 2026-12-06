import SwiftUI

struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedCourse: CourseBlock?
    /// 最近一次同步检测到的课表异动（顶部横幅用）
    @State private var changeSection: CourseChangeSummary.Section?
    /// 正在编辑节次时间
    @State private var editingPeriods = false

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

                if model.termStartIsDerived {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.clock")
                        Text("第 \(model.week) 周按校历推算；可在「我的 → 学期起始日」改成实际日期")
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                }

                if usesDefaultPeriodTimes {
                    Button {
                        editingPeriods = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.badge.exclamationmark")
                            Text("节次时间还是默认表（第 1 节 08:00）；与你学校不同就点这里改")
                                .lineLimit(2)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                    }
                    .buttonStyle(.plain)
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
            .sheet(isPresented: $editingPeriods) {
                NavigationStack {
                    PeriodTimesEditorView()
                }
            }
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

    /// 节次时间是否还是出厂默认（用户没改过）
    ///
    /// 默认表从上游照抄（第 1 节 08:00），但各校作息不同 ——
    /// 天津工业大学第 1 节其实是 08:20，所以这边要显眼地提示可以改。
    private var usesDefaultPeriodTimes: Bool {
        model.periodTimes == defaultPeriodTimes()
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
