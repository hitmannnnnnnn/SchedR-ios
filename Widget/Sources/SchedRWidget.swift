import WidgetKit
import SwiftUI

struct ScheduleEntry: TimelineEntry {
    let date: Date
}

struct ScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScheduleEntry {
        ScheduleEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (ScheduleEntry) -> Void) {
        completion(ScheduleEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScheduleEntry>) -> Void) {
        let entry = ScheduleEntry(date: .now)
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ScheduleWidgetView: View {
    var entry: ScheduleEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SchedR")
                .font(.caption.weight(.semibold))
            Text("暂无课程")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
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
        .description("查看今日课程与下节课")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
