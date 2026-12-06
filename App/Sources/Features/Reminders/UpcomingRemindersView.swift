import SwiftUI

/// 「即将提醒」：这一周会发出哪些通知。
///
/// 为什么需要这一屏：iOS 的通知是**提前一次性排好**的（系统上限 64 条），
/// 用户看不到 App 到底排了什么。以前只能等通知弹出来才知道，
/// 现在可以核对「明天早八有没有提醒」「是不是把周末也算进去了」。
///
/// 注意：这里显示的是**计划**，不是系统待发队列。
/// 两者可能不一致（比如通知权限被关掉，计划有、系统里没有），
/// 所以顶部会提示权限状态。
struct UpcomingRemindersView: View {
    @Environment(AppModel.self) private var model

    @State private var authorized: Bool?
    @State private var plan: [ReminderPlanner.Planned] = []

    private var term: TermSpec {
        if let schedule = model.schedule {
            return TermSpec(xnm: schedule.xnm, term: schedule.term)
        }
        return TermCalculator.autoTerm()
    }

    var body: some View {
        List {
            if !model.settings.classReminderEnabled {
                Section {
                    Label("上课提醒已关闭", systemImage: "bell.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("到「我的 → 上课提醒」里打开。")
                }
            } else if authorized == false {
                Section {
                    Label("系统通知权限未开启", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } footer: {
                    Text("下面列出的是 App 的计划；权限没开时系统不会真的弹出。到「设置 → 通知 → SchedR」里打开。")
                }
            }

            if groups.isEmpty {
                Section {
                    ContentUnavailableView(
                        "接下来 7 天没有要提醒的课",
                        systemImage: "bell",
                        description: Text("检查是否设了学期起始日，以及本周是否有课")
                    )
                }
            } else {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    Section(group.title) {
                        ForEach(group.items) { item in
                            row(item)
                        }
                    }
                }
            }

            Section {
                LabeledContent("共 \(plan.count) 条", value: "未来 7 天")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("即将提醒")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
    }

    private var groups: [(title: String, items: [ReminderPlanner.Planned])] {
        ReminderPlanner.groupByDay(plan)
    }

    private func row(_ item: ReminderPlanner.Planned) -> some View {
        HStack(spacing: 10) {
            Text(timeText(item.fireDate))
                .font(.subheadline.monospacedDigit())
                .frame(width: 52, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.courseName).font(.subheadline)
                HStack(spacing: 6) {
                    Text(kindLabel(item.kind))
                    if !item.place.isEmpty { Text(item.place) }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func kindLabel(_ kind: ReminderPlanner.Kind) -> String {
        switch kind {
        case .before: return "课前 \(model.settings.classReminderAdvanceMinutes) 分钟"
        case .start: return "上课"
        case .end: return "下课"
        }
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func reload() async {
        plan = ReminderPlanner.plan(
            settings: model.settings,
            courses: model.allCourses,
            term: term,
            horizonDays: 7
        )
        authorized = await ClassReminderScheduler.isAuthorized()
    }
}
