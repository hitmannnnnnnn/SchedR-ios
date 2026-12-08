import Combine
import SwiftUI

/// 日程页：今日课程时间轴。
///
/// 数据全部来自既有的合并/调课/隐藏逻辑（`AgendaBuilder.todayCourses`），
/// 所以它和课表页对「今天上什么」永远给出同一个答案。
///
/// 每 10 秒刷新一次「现在」：不做秒级，按分钟展示足够，
/// 秒级会让整个列表持续重组。
struct AgendaView: View {
    var embedded = false
    @Environment(AppModel.self) private var model

    @State private var now = Date()
    private let ticker = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if embedded { content } else { NavigationStack { content } }
        }
    }

    private var content: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    nowCard
                    timeline
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("日程")
            .navigationBarTitleDisplayMode(.inline)
            .onReceive(ticker) { now = $0 }
    }

    // MARK: - 数据

    private var calendar: Calendar { .current }

    private var todayWeekday: Int { WeekdayIndex.mondayBased(from: now) }

    private var currentWeek: Int { EffectiveCourses.currentWeek(model.settings, now: now) }

    private var inTerm: Bool {
        // 用推算后的起始日判定；直接读 termStartEpochDay 会把它当 0（没设过），
        // 于是整页永远「今天没有课」。
        AgendaBuilder.isInTerm(settings: model.settings, today: now)
    }

    private var todaysCourses: [CourseBlock] {
        guard inTerm, currentWeek > 0 else { return [] }
        return AgendaBuilder.todayCourses(
            courses: model.allCourses,
            adjustments: model.adjustments,
            hidden: model.settings.hiddenCourses,
            week: currentWeek,
            dayOfWeek: todayWeekday
        )
    }

    private var rows: [AgendaBuilder.Row] {
        AgendaBuilder.buildRows(courses: todaysCourses, periodTimes: model.periodTimes, now: now)
    }

    private var ongoing: AgendaBuilder.CourseRow? {
        rows.compactMap(\.courseRow).first { $0.state == .ongoing }
    }

    private var upcoming: AgendaBuilder.CourseRow? {
        rows.compactMap(\.courseRow).first { $0.state == .next }
    }

    // MARK: - 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WeekdayIndex.shortName(todayWeekday) + " · 今天")
                .font(.title2.weight(.semibold))
            HStack(spacing: 8) {
                Text(dateText)
                if inTerm, currentWeek > 0 {
                    Text("第 \(currentWeek) 周")
                }
                if let range = AgendaBuilder.timeRangeText(
                    courses: todaysCourses, periodTimes: model.periodTimes
                ) {
                    Text(range)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)

            periodDots
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    /// 今天第几节有课：每节一个小方块，有课的点亮。
    /// 数据来自 `AgendaBuilder.periodDots`，与时间轴同源。
    @ViewBuilder
    private var periodDots: some View {
        let dots = AgendaBuilder.periodDots(courses: todaysCourses)
        let active = AgendaBuilder.activePeriod(periodTimes: model.periodTimes, now: now)
        if !todaysCourses.isEmpty {
            HStack(spacing: 3) {
                ForEach(Array(dots.enumerated()), id: \.offset) { index, name in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(
                            name == nil
                                ? Color.secondary.opacity(0.18)
                                : (index + 1 == active ? Color.accentColor
                                                       : Color.accentColor.opacity(0.45))
                        )
                        .frame(width: 12, height: 4)
                }
                Spacer()
            }
            .padding(.top, 2)
        }
    }

    private var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日"
        return formatter.string(from: now)
    }

    // MARK: - 大卡：此刻

    @ViewBuilder
    private var nowCard: some View {
        if !inTerm {
            card {
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        model.termPhase.bannerText ?? "今天没有课",
                        systemImage: "calendar.badge.exclamationmark"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                    if case .afterEnd = model.termPhase {
                        Text("学期结束后不显示「今天上什么」——课表已按最后一周保留，可到「课表」页查看。")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        } else if let ongoing {
            card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("正在上课")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                        Spacer()
                        Text(remainingText(for: ongoing))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(ongoing.course.name)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 10) {
                        if !ongoing.course.place.isEmpty {
                            Label(ongoing.course.place, systemImage: "location")
                        }
                        Text("\(ongoing.startText)-\(ongoing.endText)")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    ProgressView(value: ongoing.progress)
                        .tint(.accentColor)
                }
            }
        } else if let upcoming {
            card {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("下一节")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(upcoming.course.name)
                            .font(.headline)
                        HStack(spacing: 10) {
                            Text(upcoming.startText).monospacedDigit()
                            if !upcoming.course.place.isEmpty {
                                Label(upcoming.course.place, systemImage: "location")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(countdownText(to: upcoming))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        } else if todaysCourses.isEmpty {
            card {
                Label("今天没有课", systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else {
            card {
                Label("今天的课都上完了", systemImage: "moon.stars")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - 时间轴

    private var timeline: some View {
        // 正在上的课已经由大卡表达，时间轴里去掉它，避免同一门课出现两次
        let visible = rows.filter { row in
            if case .course(let courseRow) = row, courseRow.state == .ongoing { return false }
            return true
        }

        return VStack(alignment: .leading, spacing: 0) {
            if !todaysCourses.isEmpty {
                Text("今日课程")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }

            ForEach(Array(visible.enumerated()), id: \.offset) { _, row in
                switch row {
                case .now:
                    nowDivider
                case .course(let courseRow):
                    courseRowView(courseRow)
                }
            }
        }
    }

    private var nowDivider: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(.tint)
                .frame(width: 6, height: 6)
            Text("现在")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.tint)
            Rectangle()
                .fill(.tint.opacity(0.35))
                .frame(height: 1)
        }
        .padding(.vertical, 6)
    }

    private func courseRowView(_ row: AgendaBuilder.CourseRow) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.startText)
                    .font(.subheadline.monospacedDigit())
                Text(row.endText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 52, alignment: .trailing)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.course.name)
                    .font(.subheadline.weight(row.state == .next ? .semibold : .regular))
                    .strikethrough(row.state == .done, color: .secondary)
                HStack(spacing: 8) {
                    if !row.course.place.isEmpty {
                        Text(row.course.place)
                    }
                    if !row.course.teacher.isEmpty {
                        Text(row.course.teacher)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                if row.state == .next {
                    Text("下一节")
                        .font(.system(size: 9))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.tint.opacity(0.15), in: Capsule())
                        .foregroundStyle(.tint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .opacity(row.state == .done ? 0.5 : 1)
    }

    // MARK: - 文案

    private func remainingText(for row: AgendaBuilder.CourseRow) -> String {
        guard let endMinutes = AgendaBuilder.endMinutes(
            model.periodTimes, row.course.endPeriod, fallbackIndex: true
        ) else { return "" }
        let remaining = endMinutes - AgendaBuilder.minutes(of: now)
        if remaining <= 0 { return "即将下课" }
        return "还有 \(remaining) 分钟"
    }

    private func countdownText(to row: AgendaBuilder.CourseRow) -> String {
        guard let startMinutes = AgendaBuilder.startMinutes(
            model.periodTimes, row.course.startPeriod, fallbackIndex: true
        ) else { return "" }
        let minutes = startMinutes - AgendaBuilder.minutes(of: now)
        if minutes <= 0 { return "马上开始" }
        if minutes < 60 { return "\(minutes) 分钟后" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分后"
    }
}
