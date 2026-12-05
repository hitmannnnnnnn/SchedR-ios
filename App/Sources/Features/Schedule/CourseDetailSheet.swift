import SwiftUI

/// 点课表格子弹出的详情。
struct CourseDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let course: CourseBlock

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
        .presentationDetents([.medium, .large])
    }

    private var timeText: String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let day = (1...7).contains(course.dayOfWeek) ? names[course.dayOfWeek - 1] : "—"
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
