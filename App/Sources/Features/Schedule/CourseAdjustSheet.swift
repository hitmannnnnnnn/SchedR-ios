import SwiftUI

/// 调课表单：把这门课在**指定周**挪到另一个时间，或者干脆停掉。
///
/// 与「隐藏课程」的区别：
///  · 隐藏是永久的、按整门课生效；
///  · 这里是**某一周的一次性调整**（老师出差、临时换教室），
///    教务系统不会同步，所以存在本地。
struct CourseAdjustSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let course: CourseBlock
    /// 默认填当前周
    let week: Int
    /// 点进来时预选的动作（停课 / 调课）
    var initialKind: CourseAdjustmentDraft.Kind = .suspend

    @State private var draft = CourseAdjustmentDraft()
    @State private var errorText: String?

    private var weekdayNames: [String] { WeekdayIndex.names }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("动作", selection: $draft.kind) {
                        ForEach(CourseAdjustmentDraft.Kind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    Stepper("生效周：第 \(draft.week) 周", value: $draft.week, in: 1...30)
                } footer: {
                    Text("只影响这一周，其他周照常。教务系统不会同步这条改动。")
                }

                if draft.kind == .move {
                    Section("改到") {
                        Picker("星期", selection: $draft.targetDay) {
                            ForEach(1...7, id: \.self) { day in
                                Text(weekdayNames[day - 1]).tag(day)
                            }
                        }
                        Stepper("开始节：\(draft.targetStartPeriod)",
                                value: $draft.targetStartPeriod, in: 1...12)
                        Stepper("结束节：\(draft.targetEndPeriod)",
                                value: $draft.targetEndPeriod, in: 1...12)
                        TextField("地点（留空沿用原地点）", text: $draft.targetPlace)
                    }
                }

                Section("备注（可留空）") {
                    TextField("例如：老师出差", text: $draft.note)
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
                            Text("保存").fontWeight(.semibold)
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle(draft.kind == .suspend ? "本周停课" : "本周调课")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                draft.kind = initialKind
                draft.week = max(week, 1)
                // 调课默认挪到原位置的下一节，省得用户手动调
                draft.targetDay = course.dayOfWeek
                draft.targetStartPeriod = course.startPeriod
                draft.targetEndPeriod = course.endPeriod
                draft.targetPlace = course.place
            }
        }
    }

    private func save() {
        do {
            let item = try draft.build(course: course)
            guard model.upsertAdjustment(item) else {
                // 写盘失败：不能 dismiss，否则用户以为设上了
                errorText = "保存失败：本地写入出错（可能磁盘空间不足）"
                return
            }
            dismiss()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "保存失败"
        }
    }
}
