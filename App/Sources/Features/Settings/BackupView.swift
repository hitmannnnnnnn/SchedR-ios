import SwiftUI

/// 备份与恢复。
///
/// 恢复是破坏性操作：先弹确认，执行前 `BackupManager` 还会自动留一份当前数据。
struct BackupView: View {
    @Environment(AppModel.self) private var model

    @State private var manager = BackupManager()
    @State private var entries: [BackupManager.Entry] = []
    @State private var message: String?
    @State private var isError = false
    @State private var working = false
    @State private var pendingRestore: BackupManager.Entry?

    var body: some View {
        List {
            Section {
                Toggle(
                    "每天自动备份",
                    isOn: Binding(
                        get: { manager.autoEnabled },
                        set: { manager.setAutoEnabled($0) }
                    )
                )
            } footer: {
                Text("iOS 没有后台定时任务，自动备份会在 App 回到前台且距上次超过 24 小时时执行。")
            }

            Section {
                Button {
                    createBackup(includeAccounts: true)
                } label: {
                    Label("立即备份（含账号）", systemImage: "externaldrive.badge.plus")
                }
                .disabled(working)

                Button {
                    createBackup(includeAccounts: false)
                } label: {
                    Label("仅备份课表与设置（不含账号）", systemImage: "externaldrive.badge.minus")
                }
                .disabled(working)
            } footer: {
                Text("含账号的备份里有学号与加密后的密码。恢复后需要重新登录教务系统。")
            }

            if working {
                Section {
                    HStack {
                        ProgressView()
                        Text("处理中…").font(.footnote)
                    }
                }
            }

            if let message {
                Section {
                    Label(
                        message,
                        systemImage: isError ? "exclamationmark.triangle" : "checkmark.circle"
                    )
                    .font(.footnote)
                    .foregroundStyle(isError ? Color.red : Color.green)
                }
            }

            if entries.isEmpty {
                Section {
                    ContentUnavailableView(
                        "还没有备份",
                        systemImage: "externaldrive",
                        description: Text("上面可以手动创建一份")
                    )
                }
            } else {
                Section("已有备份（\(entries.count)）") {
                    ForEach(entries, id: \.url) { entry in
                        Button {
                            pendingRestore = entry
                        } label: {
                            row(entry)
                        }
                        .foregroundStyle(.primary)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                delete(entry)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .confirmationDialog(
            "恢复备份会覆盖当前数据",
            isPresented: Binding(
                get: { pendingRestore != nil },
                set: { if !$0 { pendingRestore = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("恢复", role: .destructive) {
                if let entry = pendingRestore { restore(entry) }
                pendingRestore = nil
            }
            Button("取消", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("恢复前会自动把当前数据备份一份，误操作还能退回来。")
        }
    }

    // MARK: - 行

    private func row(_ entry: BackupManager.Entry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(entry.title).font(.subheadline.weight(.medium))
                if !entry.includesAccounts {
                    Text("不含账号")
                        .font(.system(size: 9))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(formatted(entry.createdAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("\(entry.fileCount) 个文件 · \(sizeText(entry.sizeBytes)) · 版本 \(entry.appVersion)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 操作

    private func reload() {
        entries = manager.list()
    }

    private func createBackup(includeAccounts: Bool) {
        guard !working else { return }
        working = true
        message = nil
        // 写 ZIP 可能较大，放到后台
        let manager = self.manager
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try manager.create(includeAccounts: includeAccounts)
                DispatchQueue.main.async {
                    working = false
                    isError = false
                    message = "备份完成"
                    reload()
                }
            } catch {
                DispatchQueue.main.async {
                    working = false
                    isError = true
                    message = (error as? LocalizedError)?.errorDescription ?? "备份失败"
                }
            }
        }
    }

    private func restore(_ entry: BackupManager.Entry) {
        guard !working else { return }
        working = true
        message = nil
        let manager = self.manager
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let outcome = try manager.restore(entry.url)
                DispatchQueue.main.async {
                    working = false
                    isError = !outcome.ok
                    message = outcome.message
                    reload()
                    // 覆盖了磁盘就要把内存里的设置与课表一起刷新，
                    // 否则会显示「恢复了但界面没变」，用户只能杀进程
                    Task { @MainActor in model.reloadAfterRestore() }
                }
            } catch {
                DispatchQueue.main.async {
                    working = false
                    isError = true
                    message = (error as? LocalizedError)?.errorDescription ?? "恢复失败"
                }
            }
        }
    }

    private func delete(_ entry: BackupManager.Entry) {
        _ = manager.delete(entry.url)
        reload()
    }

    // MARK: - 格式化

    private func formatted(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func sizeText(_ bytes: Int64) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
        }
        if bytes >= 1024 {
            return "\(bytes / 1024) KB"
        }
        return "\(bytes) B"
    }
}

#Preview {
    NavigationStack { BackupView() }
        .environment(AppModel())
}
