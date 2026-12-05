import SwiftUI

/// 每周固定事务（例会、实验、训练…）。
///
/// 这些块不显示在课表网格上，但会让「空闲时间块分析」把它们算作已占用。
struct BusyBlocksView: View {
    @Environment(AppModel.self) private var model

    @State private var showingAdd = false
    @State private var errorText: String?

    private let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private var blocks: [BusyBlock] {
        model.settings.busyBlocks.sorted { lhs, rhs in
            if lhs.dayOfWeek != rhs.dayOfWeek { return lhs.dayOfWeek < rhs.dayOfWeek }
            return lhs.startMin < rhs.startMin
        }
    }

    var body: some View {
        List {
            if blocks.isEmpty {
                ContentUnavailableView(
                    "还没有固定事务",
                    systemImage: "calendar.badge.clock",
                    description: Text("加上之后，「空闲时间」统计才不会把你实际有事的时间算成空闲")
                )
            } else {
                Section("每周固定事务（\(blocks.count)）") {
                    ForEach(blocks) { block in
                        HStack(spacing: 8) {
                            Text(weekdayName(block.dayOfWeek))
                                .font(.caption.weight(.medium))
                                .frame(width: 30, alignment: .leading)
                            Text("\(MinuteClock.text(block.startMin))-\(MinuteClock.text(block.endMin))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(block.title)
                                .font(.subheadline)
                            Spacer()
                        }
                        .padding(.vertical, 2)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                remove(block)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("固定事务")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            BusyBlockEditorView { block in
                model.updateSettings { settings in
                    settings.busyBlocks.append(block)
                }
            }
        }
    }

    private func weekdayName(_ day: Int) -> String {
        guard (1...7).contains(day) else { return "—" }
        return weekdayNames[day - 1]
    }

    private func remove(_ block: BusyBlock) {
        model.updateSettings { settings in
            settings.busyBlocks.removeAll { $0.id == block.id }
        }
    }
}

struct BusyBlockEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let onSaved: (BusyBlock) -> Void

    @State private var draft = BusyBlockDraft()
    @State private var errorText: String?

    private let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    var body: some View {
        NavigationStack {
            Form {
                Section("内容") {
                    TextField("名称，例如「组会」", text: $draft.title)
                    Picker("星期", selection: $draft.dayOfWeek) {
                        ForEach(1...7, id: \.self) { day in
                            Text(weekdayNames[day - 1]).tag(day)
                        }
                    }
                }

                Section("时间") {
                    DatePicker(
                        "开始",
                        selection: binding(for: \.startMinute),
                        displayedComponents: .hourAndMinute
                    )
                    DatePicker(
                        "结束",
                        selection: binding(for: \.endMinute),
                        displayedComponents: .hourAndMinute
                    )
                }

                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        save()
                    } label: {
                        HStack {
                            Spacer()
                            Text("添加").fontWeight(.semibold)
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("固定事务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    /// 分钟数 ↔ Date 的双向绑定（只取时分）
    private func binding(for keyPath: WritableKeyPath<BusyBlockDraft, Int>) -> Binding<Date> {
        Binding(
            get: {
                let minutes = draft[keyPath: keyPath]
                var components = DateComponents()
                components.hour = minutes / 60
                components.minute = minutes % 60
                return Calendar.current.date(from: components) ?? Date()
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
                draft[keyPath: keyPath] = minutes
                errorText = nil
            }
        )
    }

    private func save() {
        do {
            let id = Int64(Date().timeIntervalSince1970 * 1000)
            let block = try draft.build(id: id)
            onSaved(block)
            dismiss()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "保存失败"
        }
    }
}
