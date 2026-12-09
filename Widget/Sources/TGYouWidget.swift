import WidgetKit
import SwiftUI

struct ScheduleEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let sharedContainerAvailable: Bool
}

struct ScheduleProvider: TimelineProvider {
    private func loadEntry() -> ScheduleEntry {
        let snapshot = WidgetSnapshotStore.loadShared()
        // 读完再取时间，避免同步写入发生在读取期间被判成未来快照。
        return ScheduleEntry(date: .now, snapshot: snapshot ?? .empty,
                             sharedContainerAvailable: snapshot != nil)
    }

    func placeholder(in context: Context) -> ScheduleEntry {
        ScheduleEntry(date: .now, snapshot: .empty, sharedContainerAvailable: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let entry = loadEntry()
        // 快照由主 App 在同步成功后刷新；这里半小时兜底重读一次
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

/// 小号突出一门课，中号展示三门；不改变主 App 的快照与刷新协议。
struct ScheduleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    var entry: ScheduleEntry

    private let accent = Color(red: 0.65, green: 0.43, blue: 0.95)
    private var compact: Bool { family == .systemSmall }
    private var current: Bool { entry.sharedContainerAvailable && entry.snapshot.isCurrent(on: entry.date) }
    private var unavailable: Bool { !entry.sharedContainerAvailable }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 9) {
            header
            if !current || entry.snapshot.courses.isEmpty {
                emptyState
            } else if compact, let course = entry.snapshot.courses.first {
                smallCourse(course)
            } else {
                courseList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(red: 0.16, green: 0.12, blue: 0.23), Color(red: 0.09, green: 0.09, blue: 0.13)]
                    : [Color(red: 0.96, green: 0.93, blue: 1), Color(red: 0.99, green: 0.98, blue: 1)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.date, format: .dateTime.month(.twoDigits).day().weekday(.abbreviated).locale(Locale(identifier: "zh_CN")))
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("今日日程")
                    .font(.system(size: compact ? 17 : 18, weight: .bold))
            }
            Spacer(minLength: 0)
            if current && entry.snapshot.week > 0 {
                Text("第 \(entry.snapshot.week) 周")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.12), in: Capsule())
                    .fixedSize()
            } else {
                Text("周次不可用")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyState: some View {
        HStack(spacing: compact ? 0 : 18) {
            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: unavailable ? "lock" : (current ? "sun.max" : "arrow.triangle.2.circlepath"))
                    .font(.system(size: compact ? 22 : 25, weight: .medium))
                    .foregroundStyle(accent)
                    .padding(.bottom, 2)
                Text(unavailable ? "无法共享日程" : (current ? "今天没有课" : "日程待同步"))
                    .font(.system(size: compact ? 18 : 22, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(unavailable ? "当前签名不支持 App Group" : (current ? "留一点时间给自己" : "打开 TGYou 更新日程"))
                    .font(.system(size: compact ? 10 : 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            if !compact {
                Spacer(minLength: 0)
                Image(systemName: current ? "books.vertical" : "calendar")
                    .font(.system(size: 58, weight: .ultraLight))
                    .foregroundStyle(accent.opacity(colorScheme == .dark ? 0.35 : 0.25))
                    .rotationEffect(.degrees(-10))
                    .accessibilityHidden(true)
                    .padding(.trailing, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func smallCourse(_ course: WidgetSnapshot.Course) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(course.timeText.isEmpty ? course.periodText : course.timeText)
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent)
            Text(course.name)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if !course.place.isEmpty {
                    Image(systemName: "mappin.and.ellipse")
                    Text(course.place).lineLimit(1)
                } else {
                    Text(course.periodText).lineLimit(1)
                }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
        }
    }

    private var courseList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(entry.snapshot.courses.prefix(3)) { course in
                HStack(spacing: 9) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(course.timeText.isEmpty ? "—" : course.timeText)
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(accent)
                        Text(course.periodText)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 48, alignment: .leading)
                    Capsule()
                        .fill(CoursePalette.color(for: course.name))
                        .frame(width: 3, height: 25)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(course.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if !course.place.isEmpty {
                            Text(course.place)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity, alignment: .leading)
            }
            if entry.snapshot.courses.count > 3 {
                Text("另有 \(entry.snapshot.courses.count - 3) 门课程")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 3)
            }
        }
    }
}

@main
struct TGYouWidget: Widget {
    let kind: String = "SchedRWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScheduleProvider()) { entry in
            ScheduleWidgetView(entry: entry)
        }
        .configurationDisplayName("今日日程")
        .description("查看今日课程安排与教学周次")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
