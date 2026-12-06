import SwiftUI

/// 考试安排：考场、座位、倒计时。
///
/// 数据来自 Python 侧 `urp_bridge.fetch_exams`（页面抓取），
/// 与成绩共用 `ScoreRepository`；会话失效时 `needsLogin`，提示重新登录。
struct ExamView: View {
    @State private var page: ScoreRepository.ExamsPage?
    @State private var errorMessage: String?
    @State private var loading = false

    private let repository = ScoreRepository()
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if loading && page == nil {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("正在查询考试安排…")
                        Spacer()
                    }
                }
            }

            if let page, !page.items.isEmpty {
                Section("考试安排（\(page.items.count)）") {
                    ForEach(page.items) { item in
                        ExamRow(item: item)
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
                        "暂无考试安排",
                        systemImage: "calendar.badge.clock",
                        description: Text("教务系统还没有发布考试安排")
                    )
                }
            }
        }
        .navigationTitle("考试安排")
        .navigationBarTitleDisplayMode(.inline)
        .task { load() }
        .refreshable { load() }
    }

    /// 会话过期时点一下：走主流程重新登录（需要验证码会弹框），
    /// 登录成功后重查本页。
    private func relogin() {
        let started = model.reloginWithSavedCredentials()
        guard started else {
            let text = model.phase.message
            errorMessage = text.isEmpty
                ? "无法自动重新登录，请到「我的」里重新输入账号密码"
                : text
            return
        }
        Task {
            // 等同步结束（最多 90 秒），再重查考试安排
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
            let result = repository.fetchExams()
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

// MARK: - 单条考试

private struct ExamRow: View {
    let item: ExamItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.course)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if let countdown {
                    Text(countdown)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.15), in: Capsule())
                        .foregroundStyle(tint)
                }
            }

            if !item.timeText.isEmpty {
                Label(item.timeText, systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                if !item.place.isEmpty {
                    Label(item.place, systemImage: "mappin.and.ellipse")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !item.seat.isEmpty {
                    Label("座位 \(item.seat)", systemImage: "chair")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !item.name.isEmpty || !item.teacher.isEmpty {
                Text([item.name, item.teacher].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    /// 距考试还有多久。`startAt == 0` 表示教务没给结构化时间，不显示。
    private var countdown: String? {
        guard item.startAt > 0 else { return nil }
        let start = Date(timeIntervalSince1970: Double(item.startAt) / 1000)
        let interval = start.timeIntervalSinceNow
        if interval <= 0 { return "已结束" }

        let days = Int(interval / 86400)
        if days >= 1 { return "还有 \(days) 天" }
        let hours = Int(interval / 3600)
        if hours >= 1 { return "还有 \(hours) 小时" }
        return "即将开始"
    }

    private var tint: Color {
        guard item.startAt > 0 else { return .secondary }
        let interval = Date(timeIntervalSince1970: Double(item.startAt) / 1000)
            .timeIntervalSinceNow
        if interval <= 0 { return .secondary }
        return interval < 86400 ? .orange : .blue
    }
}

#Preview {
    NavigationStack { ExamView() }
}
