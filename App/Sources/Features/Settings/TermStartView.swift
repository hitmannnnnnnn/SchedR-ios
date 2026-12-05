import SwiftUI

/// 学期起始日（第 1 周第一天）。
///
/// 影响的东西很多：周次推算、课表默认看第几周、上课提醒的日期、统计页的「本周」。
/// 之前只能靠校历同步自动填入，用户无法修正，这里补上手动设置。
struct TermStartView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var selectedDate: Date = Date()
    @State private var loaded = false

    private var term: TermSpec {
        if let schedule = model.schedule {
            return TermSpec(xnm: schedule.xnm, term: schedule.term)
        }
        return TermCalculator.autoTerm()
    }

    private var currentText: String {
        if model.settings.termStartEpochDay > 0 {
            let date = EpochDay.date(from: model.settings.termStartEpochDay)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy 年 M 月 d 日（E）"
            formatter.locale = Locale(identifier: "zh_CN")
            return formatter.string(from: date)
        }
        let computed = model.settings.termStart(for: term)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy 年 M 月 d 日（E）"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: computed) + "（按校历推算）"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("当前", value: currentText)
                LabeledContent("学期", value: term.label)
            } footer: {
                Text("学期起始日决定「第几周」。设错了课表会整体偏移一周。")
            }

            Section("设置第 1 周的第一天") {
                DatePicker(
                    "日期",
                    selection: $selectedDate,
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
            }

            Section {
                Button {
                    model.updateSettings { settings in
                        settings.termStartEpochDay = EpochDay.day(from: selectedDate)
                        settings.termStartXnm = term.xnm
                        settings.termStartTerm = term.term
                    }
                    Task { await model.rescheduleReminders() }
                    dismiss()
                } label: {
                    HStack {
                        Spacer()
                        Text("保存为学期起始日").fontWeight(.semibold)
                        Spacer()
                    }
                }

                Button("恢复按校历推算") {
                    model.updateSettings { settings in
                        settings.termStartEpochDay = 0
                        settings.termStartXnm = 0
                        settings.termStartTerm = 0
                    }
                    Task { await model.rescheduleReminders() }
                    dismiss()
                }
            }
        }
        .navigationTitle("学期起始日")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !loaded else { return }
            if model.settings.termStartEpochDay > 0 {
                selectedDate = EpochDay.date(from: model.settings.termStartEpochDay)
            } else {
                selectedDate = model.settings.termStart(for: term)
            }
            loaded = true
        }
    }
}
