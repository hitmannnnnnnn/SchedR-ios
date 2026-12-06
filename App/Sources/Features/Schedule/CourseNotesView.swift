import SwiftUI

/// 某门课的笔记：作业 / 笔记 / 考点共用一处。
struct CourseNotesView: View {
    let courseName: String

    @State private var store = CourseNotesStore()
    @State private var notes: [CourseNote] = []
    @State private var editing: CourseNote?
    @State private var showingNew = false
    @State private var errorText: String?

    var body: some View {
        List {
            if notes.isEmpty {
                ContentUnavailableView(
                    "还没有记录",
                    systemImage: "text.badge.plus",
                    description: Text("记下这门课要交的作业、老师讲的要点、考试范围")
                )
            } else {
                Section("共 \(notes.count) 条") {
                    ForEach(notes) { note in
                        Button {
                            editing = note
                        } label: {
                            row(note)
                        }
                        .foregroundStyle(.primary)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                delete(note)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                toggleDone(note)
                            } label: {
                                Label(note.done ? "恢复" : "完成",
                                      systemImage: note.done ? "arrow.uturn.backward" : "checkmark")
                            }
                            .tint(.green)
                        }
                    }
                }
            }
        }
        .navigationTitle(courseName.isEmpty ? "笔记" : courseName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNew = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task { reload() }
        .alert("操作失败", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .sheet(isPresented: $showingNew) {
            NoteEditorView(courseName: courseName, existing: nil) { saved in
                guard store.upsert(saved) else {
                    errorText = "保存失败：本地写入出错（可能磁盘空间不足）"
                    return
                }
                reload()
            }
        }
        .sheet(item: $editing) { note in
            NoteEditorView(courseName: courseName, existing: note) { saved in
                guard store.upsert(saved) else {
                    errorText = "保存失败：本地写入出错（可能磁盘空间不足）"
                    return
                }
                reload()
            }
        }
    }

    private func row(_ note: CourseNote) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(note.kind.label)
                    .font(.system(size: 9))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.secondary)
                if note.done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                Spacer()
                if let remindAt = note.remindAt {
                    Text(formatted(remindAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text(note.content.isEmpty ? "（空）" : note.content)
                .font(.subheadline)
                .lineLimit(3)
        }
        .padding(.vertical, 2)
    }

    private func reload() {
        notes = store.notes(forCourse: courseName)
    }

    private func toggleDone(_ note: CourseNote) {
        var copy = note
        copy.done.toggle()
        copy.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        guard store.upsert(copy) else {
            errorText = "保存失败：本地写入出错（可能磁盘空间不足）"
            return
        }
        if copy.done { NoteReminderScheduler.cancel(noteID: copy.id) }
        reload()
    }

    private func delete(_ note: CourseNote) {
        guard store.remove(id: note.id) else {
            errorText = "删除失败：本地写入出错（可能磁盘空间不足）"
            return
        }
        NoteReminderScheduler.cancel(noteID: note.id)
        reload()
    }

    private func formatted(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: date)
    }
}

/// 新增 / 编辑一条笔记。
struct NoteEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let courseName: String
    let existing: CourseNote?
    let onSaved: (CourseNote) -> Void

    @State private var kind: NoteKind = .note
    @State private var content: String = ""
    @State private var remindEnabled = false
    @State private var remindDate = Date().addingTimeInterval(3600)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $kind) {
                        ForEach(NoteKind.allCases, id: \.self) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("内容") {
                    TextEditor(text: $content)
                        .frame(minHeight: 120)
                }

                Section {
                    Toggle("到点提醒我", isOn: $remindEnabled)
                    if remindEnabled {
                        DatePicker(
                            "提醒时间",
                            selection: $remindDate,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                    }
                }
            }
            .navigationTitle(existing == nil ? "新建\(kind.label)" : "编辑\(kind.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task {
                guard let existing else { return }
                kind = existing.kind
                content = existing.content
                if let remindAt = existing.remindAt {
                    remindEnabled = true
                    remindDate = Date(timeIntervalSince1970: Double(remindAt) / 1000)
                }
            }
        }
    }

    private func save() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var note = existing ?? CourseNote(
            id: UUID().uuidString, course: courseName, createdAt: now, updatedAt: now
        )
        note.kind = kind
        note.content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        note.updatedAt = now
        if remindEnabled {
            note.remindAt = Int64(remindDate.timeIntervalSince1970 * 1000)
            note.remindText = formattedRemind()
        } else {
            note.remindAt = nil
            note.remindText = ""
        }

        onSaved(note)
        Task {
            if note.remindAt != nil {
                await NoteReminderScheduler.schedule(note, courseName: courseName)
            } else {
                NoteReminderScheduler.cancel(noteID: note.id)
            }
        }
        dismiss()
    }

    private func formattedRemind() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: remindDate)
    }
}
