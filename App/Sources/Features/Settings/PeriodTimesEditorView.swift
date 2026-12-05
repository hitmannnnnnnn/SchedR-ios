import SwiftUI

/// 作息时间编辑：逐节改起止时间，可增删。
///
/// 保存后会同步重排上课提醒 —— 否则提醒时刻还停在旧作息上。
struct PeriodTimesEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [PeriodTimeEditor.Entry] = []
    @State private var errorText: String?
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                ForEach(entries.indices, id: \.self) { index in
                    row(index)
                }
                Button {
                    entries.append(PeriodTimeEditor.appended(after: entries))
                    errorText = nil
                } label: {
                    Label("增加一节", systemImage: "plus.circle")
                }
            } header: {
                Text("各节时间")
            } footer: {
                Text("格式 HH:mm，例如 08:00。保存后课表网格行数、上课提醒都会按新时间重排。")
            }

            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button("恢复默认作息") {
                    entries = PeriodTimeEditor.entries(from: defaultPeriodTimes())
                    errorText = nil
                }
            }
        }
        .navigationTitle("作息时间")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .disabled(entries.isEmpty)
            }
        }
        .task {
            guard !loaded else { return }
            entries = PeriodTimeEditor.entries(from: model.settings.periodTimes())
            loaded = true
        }
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 8) {
            Text("第 \(index + 1) 节")
                .font(.subheadline)
                .frame(width: 62, alignment: .leading)

            TextField("08:00", text: Binding(
                get: { entries[index].start },
                set: { entries[index].start = $0; errorText = nil }
            ))
            .textFieldStyle(.roundedBorder)
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.center)
            .frame(width: 78)

            Text("–").foregroundStyle(.secondary)

            TextField("08:40", text: Binding(
                get: { entries[index].end },
                set: { entries[index].end = $0; errorText = nil }
            ))
            .textFieldStyle(.roundedBorder)
            .keyboardType(.numbersAndPunctuation)
            .multilineTextAlignment(.center)
            .frame(width: 78)

            Spacer(minLength: 0)

            Button {
                entries = PeriodTimeEditor.removing(entries, at: index)
                errorText = nil
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(entries.count > 1 ? Color.red : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(entries.count <= 1)
        }
    }

    private func save() {
        do {
            let periods = try PeriodTimeEditor.build(entries)
            model.updateSettings { settings in
                settings.periodTimesJson = Self.encode(periods)
            }
            Task { await model.rescheduleReminders() }
            dismiss()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "保存失败"
        }
    }

    /// 与 `AppSettings.periodTimes()` 的读取格式一致
    private static func encode(_ periods: [PeriodTime]) -> String {
        guard let data = try? JSONEncoder().encode(periods) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

#Preview {
    NavigationStack { PeriodTimesEditorView() }
}
