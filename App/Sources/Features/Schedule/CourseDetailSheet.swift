import SwiftUI

/// 点课表格子弹出的详情。
struct CourseDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let course: CourseBlock

    /// 点「停课 / 调课」后弹出的表单种类
    @State private var adjustKind: CourseAdjustmentDraft.Kind?
    /// 撤销失败时的提示
    @State private var adjustError: String?

    /// 「本周调整」：停课 / 调课。
    ///
    /// 这块之前完全没有入口 —— 模型、存储、叠加逻辑都写好了且有测试，
    /// 但用户没法创建规则，等于功能不存在。
    @ViewBuilder
    private var adjustSection: some View {
        if currentWeek > 0 {
            Section {
                if existing.isEmpty {
                    Button {
                        adjustKind = .suspend
                    } label: {
                        Label("本周停课", systemImage: "xmark.circle")
                    }
                    Button {
                        adjustKind = .move
                    } label: {
                        Label("本周调课…", systemImage: "arrow.left.arrow.right")
                    }
                } else {
                    ForEach(existing) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.isSuspend ? "本周停课" : "本周调课")
                                    .font(.subheadline)
                                if item.isMove {
                                    Text("改到 \(WeekdayIndex.shortName(item.targetDayOfWeek)) 第 \(item.targetStartPeriod)-\(item.targetEndPeriod) 节")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if !item.note.isEmpty {
                                    Text(item.note)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                            Button("撤销") {
                                if !model.removeAdjustment(item) {
                                    adjustError = "撤销失败：本地写入出错（可能磁盘空间不足）"
                                }
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }
                    }
                }
            } header: {
                Text("第 \(currentWeek) 周调整")
            } footer: {
                Text("只影响这一周；教务系统不会同步这类改动。")
            }
        }
    }

    private var currentWeek: Int {
        EffectiveCourses.currentWeek(model.settings)
    }

    private var existing: [CourseAdjustment] {
        guard currentWeek > 0 else { return [] }
        return model.adjustments(forCourse: course.stableKey, week: currentWeek)
    }

    private var isHidden: Bool {
        CourseVisibility.isHidden(model.settings.hiddenCourses, course: course)
    }

    /// 「3 条作业 · 2 条笔记」；没有记录时显示「暂无」
    private var notesSummary: String {
        let notes = CourseNotesStore().notes(forCourse: course.name)
        guard !notes.isEmpty else { return "暂无" }
        let counts = CourseNotesStore.counts(notes)
        let parts = NoteKind.allCases.compactMap { kind -> String? in
            guard let count = counts[kind], count > 0 else { return nil }
            return "\(count) 条\(kind.label)"
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("时间", value: timeText)
                    if !course.place.isEmpty {
                        LabeledContent("地点", value: course.place)
                    }
                    if !course.teacher.isEmpty {
                        LabeledContent("教师", value: course.teacher)
                    }
                    if !course.weeksText.isEmpty {
                        LabeledContent("周次", value: course.weeksText)
                    } else if !course.weeks.isEmpty {
                        LabeledContent("周次", value: weeksText)
                    }
                    if !course.campus.isEmpty {
                        LabeledContent("校区", value: course.campus)
                    }
                }

                Section {
                    NavigationLink {
                        CourseNotesView(courseName: course.name)
                    } label: {
                        LabeledContent("笔记 / 作业 / 考点", value: notesSummary)
                    }
                }

                adjustSection

                Section {
                    Button {
                        model.updateSettings { settings in
                            settings.hiddenCourses = CourseVisibility.toggle(
                                settings.hiddenCourses, course: course
                            )
                        }
                        dismiss()
                    } label: {
                        Label(
                            isHidden ? "取消隐藏" : "隐藏这门课",
                            systemImage: isHidden ? "eye" : "eye.slash"
                        )
                    }
                } footer: {
                    Text("隐藏只影响本机显示，不会改动教务系统的数据；同步后仍然隐藏。")
                }
            }
            .navigationTitle(course.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .sheet(item: $adjustKind) { kind in
            CourseAdjustSheet(
                course: course,
                week: max(currentWeek, 1),
                initialKind: kind
            )
            .environment(model)
        }
        .alert("操作失败", isPresented: Binding(
            get: { adjustError != nil },
            set: { if !$0 { adjustError = nil } }
        )) {
            Button("好", role: .cancel) { adjustError = nil }
        } message: {
            Text(adjustError ?? "")
        }
        .presentationDetents([.medium, .large])
    }

    private var timeText: String {
        let day = WeekdayIndex.shortName(course.dayOfWeek)
        if course.startPeriod == course.endPeriod {
            return "\(day) 第 \(course.startPeriod) 节"
        }
        return "\(day) 第 \(course.startPeriod)-\(course.endPeriod) 节"
    }

    /// 连续周次压成「1-16周」，离散周次列前几个
    private var weeksText: String {
        let weeks = course.weeks.sorted()
        guard let first = weeks.first, let last = weeks.last else { return "" }
        if last - first + 1 == weeks.count {
            return first == last ? "第 \(first) 周" : "第 \(first)-\(last) 周"
        }
        return weeks.prefix(8).map(String.init).joined(separator: ",") + " 周"
    }
}
