import SwiftUI

/// 手动加一门课（教务系统里没有的，比如自习、社团）。
struct CustomCourseEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var draft = CustomCourseDraft()
    @State private var errorText: String?

    private let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    var body: some View {
        Form {
            Section("课程") {
                TextField("课名", text: $draft.name)
                TextField("地点（可留空）", text: $draft.place)
                TextField("教师（可留空）", text: $draft.teacher)
            }

            Section("时间") {
                Picker("星期", selection: $draft.dayOfWeek) {
                    ForEach(1...7, id: \.self) { day in
                        Text(weekdayNames[day - 1]).tag(day)
                    }
                }
                Stepper("开始节：\(draft.startPeriod)", value: $draft.startPeriod, in: 1...12)
                Stepper("结束节：\(draft.endPeriod)", value: $draft.endPeriod, in: 1...12)
                Picker("重复", selection: $draft.repeatMode) {
                    ForEach(CustomCourseDraft.RepeatMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("周次") {
                Stepper("开始周：\(draft.startWeek)", value: $draft.startWeek, in: 1...30)
                Stepper("结束周：\(draft.endWeek)", value: $draft.endWeek, in: 1...30)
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
            } footer: {
                Text("手动添加的课与教务课表合并显示，同步课表不会覆盖它们。")
            }
        }
        .navigationTitle("添加课程")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
        }
    }

    private func save() {
        do {
            let course = try draft.build()
            model.updateSettings { settings in
                settings.customCourses.append(course)
            }
            dismiss()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "保存失败"
        }
    }
}

/// 已隐藏的课程：可以逐个恢复，或一次全恢复。
struct HiddenCoursesView: View {
    @Environment(AppModel.self) private var model

    private var items: [(key: String, name: String)] {
        CourseVisibility.resolveNames(
            model.settings.hiddenCourses, courses: model.allCourses
        )
    }

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView(
                    "没有隐藏的课",
                    systemImage: "eye",
                    description: Text("在课表里点开任意一节课，可以把它隐藏掉")
                )
            } else {
                Section {
                    ForEach(items, id: \.key) { item in
                        Button {
                            model.updateSettings { settings in
                                settings.hiddenCourses.remove(item.key)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name.isEmpty ? "已失效的隐藏项" : item.name)
                                        .foregroundStyle(item.name.isEmpty ? Color.secondary : Color.primary)
                                    if item.name.isEmpty {
                                        Text(item.key)
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Image(systemName: "eye")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                } footer: {
                    Text("点一下即恢复显示。「已失效」表示这门课已经不在当前课表里（换了学期或教务调整）。")
                }

                Section {
                    Button("全部恢复", role: .destructive) {
                        model.updateSettings { $0.hiddenCourses = [] }
                    }
                }
            }
        }
        .navigationTitle("隐藏的课程")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { CustomCourseEditorView() }
}
