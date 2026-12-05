import WidgetKit
import SwiftUI

struct ScheduleEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry {
        ScheduleEntry(date: .now, snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        completion(ScheduleEntry(date: .now, snapshot: WidgetSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let entry = ScheduleEntry(date: .now, snapshot: WidgetSnapshotStore.load())
        // 快照由主 App 在同步成功后刷新；这里半小时兜底重读一次
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ScheduleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ScheduleEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            default: medium
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    // MARK: 小尺寸：只显示下一节

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let course = entry.snapshot.courses.first {
                Text(course.timeText.isEmpty ? course.periodText : course.timeText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(course.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if !course.place.isEmpty {
                    Text(course.place)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Rectangle()
                    .fill(CoursePalette.color(for: course.name))
                    .frame(height: 3)
                    .clipShape(Capsule())
            } else {
                Text("今天没课")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 中尺寸：今天全部课程

    private var medium: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("今天")
                    .font(.caption.weight(.semibold))
                if entry.snapshot.week > 0 {
                    Text("第 \(entry.snapshot.week) 周")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(entry.snapshot.courses.count) 门")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if entry.snapshot.courses.isEmpty {
                Text("今天没课，好好休息")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .leading)
            } else {
                ForEach(entry.snapshot.courses.prefix(4)) { course in
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(CoursePalette.color(for: course.name))
                            .frame(width: 3)
                            .clipShape(Capsule())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(course.name)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Text("\(course.timeText) \(course.periodText)\(course.place.isEmpty ? "" : " · \(course.place)")")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

@main
struct SchedRWidget: Widget {
    let kind: String = "SchedRWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScheduleProvider()) { entry in
            ScheduleWidgetView(entry: entry)
        }
        .configurationDisplayName("课程表")
        .description("查看今天的课程与下一节课")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
