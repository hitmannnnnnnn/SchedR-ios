import XCTest
@testable import SchedR

/// 课程笔记：存储、排序、计数、提醒时刻。
final class CourseNotesStoreTests: XCTestCase {

    private var directory: URL!
    private var store: CourseNotesStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-notes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = CourseNotesStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func note(
        _ id: String, course: String = "高等数学", kind: NoteKind = .note,
        content: String = "内容", done: Bool = false,
        remindAt: Int64? = nil, updatedAt: Int64 = 0
    ) -> CourseNote {
        CourseNote(
            id: id, course: course, kind: kind, content: content,
            remindAt: remindAt, done: done, updatedAt: updatedAt
        )
    }

    // MARK: - 存取

    func testUpsertAndLoad() {
        store.upsert(note("n1"))
        store.upsert(note("n2", course: "大学英语"))

        XCTAssertEqual(store.all().count, 2)
        XCTAssertEqual(store.notes(forCourse: "高等数学").count, 1)
        XCTAssertEqual(store.notes(forCourse: "大学英语").count, 1)
        XCTAssertTrue(store.notes(forCourse: "不存在的课").isEmpty)
    }

    func testUpsertReplacesSameID() {
        store.upsert(note("n1", content: "旧"))
        store.upsert(note("n1", content: "新"))
        XCTAssertEqual(store.all().count, 1)
        XCTAssertEqual(store.all().first?.content, "新")
    }

    func testRemove() {
        store.upsert(note("n1"))
        store.upsert(note("n2"))
        store.remove(id: "n1")
        XCTAssertEqual(store.all().map(\.id), ["n2"])
    }

    func testClear() {
        store.upsert(note("n1"))
        store.clear()
        XCTAssertTrue(store.all().isEmpty)
    }

    func testCorruptFileReturnsEmpty() throws {
        try Data("not json".utf8).write(to: directory.appendingPathComponent("course_notes.json"))
        XCTAssertTrue(store.all().isEmpty)
    }

    // MARK: - 排序与计数

    func testNotesForCoursePutsUndoneFirstThenNewest() {
        store.upsert(note("done", done: true, updatedAt: 300))
        store.upsert(note("undoneOld", updatedAt: 100))
        store.upsert(note("undoneNew", updatedAt: 200))

        let ordered = store.notes(forCourse: "高等数学").map(\.id)
        XCTAssertEqual(ordered, ["undoneNew", "undoneOld", "done"],
                       "未完成的在前，组内按更新时间倒序")
    }

    func testCountsByKind() {
        let notes = [
            note("1", kind: .homework),
            note("2", kind: .homework),
            note("3", kind: .note),
            note("4", kind: .point),
        ]
        let counts = CourseNotesStore.counts(notes)
        XCTAssertEqual(counts[.homework], 2)
        XCTAssertEqual(counts[.note], 1)
        XCTAssertEqual(counts[.point], 1)
    }

    func testPendingSortsByReminderThenUpdate() {
        let notes = [
            note("noRemind", updatedAt: 100),
            note("later", remindAt: 2_000, updatedAt: 50),
            note("sooner", remindAt: 1_000, updatedAt: 10),
            note("done", done: true, remindAt: 500),
        ]
        let pending = CourseNotesStore.pending(notes).map(\.id)
        XCTAssertEqual(pending, ["sooner", "later", "noRemind"],
                       "有提醒的按时间在前，没提醒的排最后，已完成的不出现")
    }

    // MARK: - 类型

    func testNoteKindLabels() {
        XCTAssertEqual(NoteKind.homework.label, "作业")
        XCTAssertEqual(NoteKind.note.label, "笔记")
        XCTAssertEqual(NoteKind.point.label, "考点")
        XCTAssertEqual(NoteKind.allCases.count, 3)
    }

    func testNoteKindRawValuesMatchKotlin() {
        // 三端的 JSON 共用，名字必须一致
        XCTAssertEqual(NoteKind.homework.rawValue, "HOMEWORK")
        XCTAssertEqual(NoteKind.note.rawValue, "NOTE")
        XCTAssertEqual(NoteKind.point.rawValue, "POINT")
    }

    // MARK: - 提醒

    func testReminderNeedsFutureTime() async {
        // await 不能直接放进 XCTAssert 的自动闭包，先取结果再断言
        let past = note("past", remindAt: 1)
        let scheduledPast = await NoteReminderScheduler.schedule(past, courseName: "课")
        XCTAssertFalse(scheduledPast, "过去的提醒不该排")

        let noTime = note("none")
        let scheduledNone = await NoteReminderScheduler.schedule(noTime, courseName: "课")
        XCTAssertFalse(scheduledNone, "没设时间的笔记不排提醒")
    }
}
