import XCTest
@testable import SchedR

/// 本地写入失败时必须**返回 false**，调用方才有机会告诉用户。
///
/// 这类问题的共同点：写盘失败以前只被静默丢弃，界面看起来成功了，
/// 下次进来数据又变回去。这里统一验证几个存储的失败语义。
final class StoreWriteFailureTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 用目录占住目标文件名，制造「必然写失败」
    private func occupyAsDirectory(_ name: String) throws {
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent(name), withIntermediateDirectories: true
        )
    }

    private func adjustment(week: Int = 3) -> CourseAdjustment {
        CourseAdjustment(
            courseKey: "高等数学|1|1-2", courseName: "高等数学", week: week,
            kind: CourseAdjustment.kindSuspend,
            targetDayOfWeek: 0, targetStartPeriod: 0, targetEndPeriod: 0,
            targetPlace: "", note: "", createdAt: 1_700_000_000_000
        )
    }

    private func note(id: String = "n1") -> CourseNote {
        CourseNote(id: id, course: "高等数学", kind: .note, content: "第三章重点")
    }

    // MARK: - 调课规则

    func testAdjustmentUpsertSucceedsNormally() {
        let store = CourseAdjustmentStore(directory: directory)
        XCTAssertTrue(store.upsert(adjustment()))
        XCTAssertEqual(store.load().count, 1)
    }

    func testAdjustmentUpsertReportsWriteFailure() throws {
        try occupyAsDirectory("course_adjustments.json")
        let store = CourseAdjustmentStore(directory: directory)
        XCTAssertFalse(store.upsert(adjustment()), "写不进去必须返回 false，不能假装成功")
    }

    /// 注意：`remove` 在「没有既有规则」时会退化成删除文件（save([])），
    /// 而删掉占位目录本身是成功的 —— 所以这里不构造「必然失败」，
    /// 而是验证真实语义：删掉已有规则后确实不在了。
    func testAdjustmentRemoveDropsExistingRule() {
        let store = CourseAdjustmentStore(directory: directory)
        let item = adjustment()
        XCTAssertTrue(store.upsert(item))
        XCTAssertEqual(store.load().count, 1)

        XCTAssertTrue(store.remove(item))
        XCTAssertTrue(store.load().isEmpty)
    }

    /// 删一个本来就不存在的规则：返回 true（目标状态已达成）
    func testAdjustmentRemoveMissingRuleIsSuccess() {
        let store = CourseAdjustmentStore(directory: directory)
        XCTAssertTrue(store.remove(adjustment(week: 9)))
        XCTAssertTrue(store.load().isEmpty)
    }

    func testAdjustmentSaveEmptyListSucceeds() {
        let store = CourseAdjustmentStore(directory: directory)
        XCTAssertTrue(store.save([]), "目标状态（没有文件）已达成，应算成功")
    }

    // MARK: - 课程笔记

    func testNoteUpsertSucceedsNormally() {
        let store = CourseNotesStore(directory: directory)
        XCTAssertTrue(store.upsert(note()))
        XCTAssertEqual(store.all().count, 1)
    }

    func testNoteUpsertReportsWriteFailure() throws {
        try occupyAsDirectory("course_notes.json")
        let store = CourseNotesStore(directory: directory)
        XCTAssertFalse(store.upsert(note()), "笔记写不进去要能被发现，否则用户以为记下了")
    }

    func testNoteRemoveReportsWriteFailure() throws {
        try occupyAsDirectory("course_notes.json")
        let store = CourseNotesStore(directory: directory)
        XCTAssertFalse(store.remove(id: "n1"))
    }

    // MARK: - JsonFileStore.remove

    func testRemoveMissingFileIsSuccess() {
        let missing = directory.appendingPathComponent("不存在.json")
        XCTAssertTrue(JsonFileStore.remove(missing), "文件本来就不在，算成功")
    }

    func testRemoveExistingFileSucceeds() throws {
        let file = directory.appendingPathComponent("有.json")
        try Data("{}".utf8).write(to: file)
        XCTAssertTrue(JsonFileStore.remove(file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
