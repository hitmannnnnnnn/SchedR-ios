import SwiftUI

/// 课表异动列表：这次同步比上次多了/改了/少了哪些课。
///
/// 上游靠前台服务 + 通知把异动推给用户；iOS 没有常驻后台，
/// 所以改成「同步时记下来，进课表页时提示」。这里展示的是最近一次同步的异动。
struct CourseChangesView: View {
    @State private var changes: [CourseChange] = []

    var body: some View {
        List {
            if changes.isEmpty {
                ContentUnavailableView(
                    "没有检测到课表变动",
                    systemImage: "checkmark.circle",
                    description: Text("同步后会在这里列出教务处改过的课")
                )
            } else {
                Section {
                    ForEach(changes) { change in
                        row(change)
                    }
                } header: {
                    Text("最近一次同步 · \(CourseChangeSummary.agoText(latestAt))")
                } footer: {
                    Text("异动来自教务系统的课表对比，不是本机的调课/停课记录。")
                }

                Section {
                    Button("清空这些提示", role: .destructive) {
                        CourseChangeStore().clear()
                        changes = []
                    }
                    .font(.footnote)
                }
            }
        }
        .navigationTitle("课表变动")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
    }

    private var latestAt: Int64 {
        CourseChangeSummary.latest(changes).first?.detectedAt ?? 0
    }

    private func row(_ change: CourseChange) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: CourseChangeSummary.symbol(change.type))
                .foregroundStyle(color(change.type))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(change.course).font(.subheadline)
                    Text(CourseChangeSummary.label(change.type))
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(color(change.type).opacity(0.12), in: Capsule())
                        .foregroundStyle(color(change.type))
                }
                if !change.detail.isEmpty {
                    Text(change.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func color(_ type: String) -> Color {
        switch type {
        case ChangeType.added: return .green
        case ChangeType.removed: return .red
        default: return .orange
        }
    }

    private func reload() {
        changes = CourseChangeStore().load()
    }
}

/// 课表页顶部的异动横幅。只在「最近一次同步确实有变动」且不太旧时显示。
struct CourseChangeBanner: View {
    let section: CourseChangeSummary.Section

    var body: some View {
        NavigationLink {
            CourseChangesView()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "bell.badge")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(section.title)
                        .font(.caption.weight(.medium))
                    Text("\(CourseChangeSummary.agoText(section.latestDetectedAt)) · 点开查看")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .buttonStyle(.plain)
    }
}
