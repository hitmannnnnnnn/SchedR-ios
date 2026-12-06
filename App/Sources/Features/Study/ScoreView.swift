import SwiftUI

/// 成绩查询：统计卡片 + 成绩明细。
///
/// 数据来自 Python 侧 `urp_bridge.fetch_scores`（页面抓取）。
/// 会话失效时返回 `needsLogin`，界面提示重新登录，**不能显示成「没有成绩」**。
struct ScoreView: View {
    @State private var page: ScoreRepository.ScoresPage?
    @State private var errorMessage: String?
    @State private var loading = false

    private let repository = ScoreRepository()
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                CetCountdownCard()
            }
            if loading && page == nil {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("正在查询成绩…")
                        Spacer()
                    }
                }
            }

            if let page, !page.items.isEmpty {
                Section {
                    StatsGrid(stats: scoreStatsOf(page.items))
                        .padding(.vertical, 4)
                } header: {
                    Text("统计")
                }

                Section("成绩明细（\(page.items.count)）") {
                    ForEach(page.items) { item in
                        ScoreRow(item: item)
                    }
                }

                if !page.note.isEmpty {
                    Section {
                        Text(page.note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } else if let page, page.needsLogin {
                Section {
                    Button {
                        relogin()
                    } label: {
                        HStack {
                            Label(page.note.isEmpty ? "需要重新登录教务系统" : page.note,
                                  systemImage: "person.badge.key")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                            Spacer()
                            Text("点此登录")
                                .font(.footnote.weight(.semibold))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } footer: {
                    Text("点一下会重新登录教务系统；如果需要图形验证码，会弹出验证码框。登录成功后这里会自动刷新。")
                }
            } else if page != nil && !loading {
                Section {
                    ContentUnavailableView(
                        "暂无成绩",
                        systemImage: "doc.text",
                        description: Text("教务系统还没有可查询的成绩，或当前学期尚未出分")
                    )
                }
            }
        }
        .navigationTitle("成绩")
        .navigationBarTitleDisplayMode(.inline)
        .task { load() }
        .refreshable { load() }
    }

    /// 会话过期时点一下：走主流程重新登录（需要验证码会弹框），成功后重查
    private func relogin() {
        guard model.reloginWithSavedCredentials() else {
            let text = model.phase.message
            errorMessage = text.isEmpty
                ? "无法自动重新登录，请到「我的」里重新输入账号密码"
                : text
            return
        }
        Task {
            let deadline = Date().addingTimeInterval(90)
            while model.isSyncing, Date() < deadline {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            load()
        }
    }

    private func load() {
        guard !loading else { return }
        loading = true
        errorMessage = nil

        let repository = self.repository
        DispatchQueue.global(qos: .userInitiated).async {
            let result = repository.fetchScores()
            DispatchQueue.main.async {
                loading = false
                switch result {
                case .success(let value):
                    page = value
                case .failure(let error):
                    errorMessage = error.errorDescription ?? "查询失败"
                }
            }
        }
    }
}

// MARK: - 统计卡片

private struct StatsGrid: View {
    let stats: ScoreStats

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            cell(
                stats.weightedAverage > 0 ? format(stats.weightedAverage, 1) : "—",
                "加权均分"
            )
            cell(stats.weightedGpa.map { format($0, 2) } ?? "—", "平均绩点")
            cell(format(stats.passRate, 1) + "%", "及格率")
            cell(format(stats.totalCredit, 1), "总学分")
            cell("\(stats.count)", "有效成绩")
            cell(stats.unknownCount > 0 ? "\(stats.unknownCount)" : "—", "等级制")
        }
    }

    private func cell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func format(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }
}

// MARK: - 单条成绩

private struct ScoreRow: View {
    let item: ScoreItem

    private var level: ScoreLevel { scoreLevelOf(item.score) }

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 3, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.course)
                    .font(.subheadline)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(item.score.isEmpty ? "—" : item.score)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        var parts: [String] = []
        if !item.nature.isEmpty { parts.append(item.nature) }
        if !item.credit.isEmpty { parts.append("\(item.credit) 学分") }
        if !item.gpa.isEmpty { parts.append("绩点 \(item.gpa)") }
        if !item.term.isEmpty { parts.append(item.term) }
        return parts.isEmpty ? level.label : parts.joined(separator: " · ")
    }

    private var color: Color {
        switch level {
        case .excellent: return .green
        case .good: return .blue
        case .middle: return .orange
        case .pass: return .teal
        case .fail: return .red
        case .unknown: return .secondary
        }
    }
}

#Preview {
    NavigationStack { ScoreView() }
}
