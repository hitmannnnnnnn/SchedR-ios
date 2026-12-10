import XCTest
@testable import TGYou

/// 设置持久化：默认值、夹取、损坏兜底、外部改动重载。
///
/// 设置是「整体覆盖写」，一旦读写出问题就是用户配置全丢，
/// 所以这里重点验证**兜底**而不是正常往返。
final class SettingsStoreTests: XCTestCase {
    // 合成设置 JSON：新默认与已有用户配置分开验证。
    func testReminderDefaultAndSavedOverride() throws {
        XCTAssertEqual(AppSettings().classReminderAdvanceMinutes, 20)
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(AppSettings.self, from: Data("{}".utf8)).classReminderAdvanceMinutes, 20)
        XCTAssertEqual(try decoder.decode(AppSettings.self, from: Data("{\"classReminderAdvanceMinutes\":10}".utf8)).classReminderAdvanceMinutes, 10)
    }

    private var directory: URL!
    private var file: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("settings.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 基本

    func testDefaultsWhenFileMissing() {
        let store = SettingsStore(directory: directory)
        XCTAssertEqual(store.current.baseUrl, SchedRDefaults.defaultBaseURL)
        XCTAssertEqual(store.current.termWeeks, 16)
    }

    func testSaveThenReadFromNewInstance() {
        let store = SettingsStore(directory: directory)
        store.update { settings in
            settings.account = "2021001"
            settings.termWeeks = 18
            settings.showWeekend = false
        }

        let reopened = SettingsStore(directory: directory)
        XCTAssertEqual(reopened.current.account, "2021001")
        XCTAssertEqual(reopened.current.termWeeks, 18)
        XCTAssertFalse(reopened.current.showWeekend)
    }

    func testUpdateReturnsNormalizedValue() {
        let store = SettingsStore(directory: directory)
        let result = store.update { $0.termWeeks = 200 }
        XCTAssertEqual(result.termWeeks, 30, "返回值也应是夹取后的值")
    }

    // MARK: - 夹取与默认值

    func testEmptyBaseURLFallsBackToDefault() {
        let store = SettingsStore(directory: directory)
        store.update { $0.baseUrl = "   " }
        XCTAssertEqual(store.current.baseUrl, SchedRDefaults.defaultBaseURL)

        store.update { $0.baseUrl = "  2025.tiangong.edu.cn  " }
        XCTAssertEqual(store.current.baseUrl, "2025.tiangong.edu.cn", "首尾空白要裁掉")
    }

    func testWelcomeStepIsClamped() {
        let store = SettingsStore(directory: directory)
        store.update { $0.welcomeStep = 99 }
        XCTAssertEqual(store.current.welcomeStep, WelcomeProgress.lastStep)

        store.update { $0.welcomeStep = -5 }
        XCTAssertEqual(store.current.welcomeStep, 0)
    }

    func testTermWeeksIsClamped() {
        let store = SettingsStore(directory: directory)
        store.update { $0.termWeeks = 1 }
        XCTAssertEqual(store.current.termWeeks, 4, "下限 4")

        store.update { $0.termWeeks = 99 }
        XCTAssertEqual(store.current.termWeeks, 30, "上限 30")
    }

    func testHolidayHiddenIsTrimmedAndFiltered() {
        let store = SettingsStore(directory: directory)
        store.update { $0.holidayHidden = [" 2026-10-01 ", "", "   ", "2026-10-02"] }
        XCTAssertEqual(store.current.holidayHidden, ["2026-10-01", "2026-10-02"])
    }

    // MARK: - 损坏兜底

    func testCorruptFileFallsBackToDefaults() throws {
        try Data("这不是 JSON".utf8).write(to: file)
        let store = SettingsStore(directory: directory)
        XCTAssertEqual(store.current.baseUrl, SchedRDefaults.defaultBaseURL)
        XCTAssertEqual(store.current.termWeeks, 16, "损坏时给默认值，而不是崩或空结构")
    }

    func testPartialJSONFillsDefaults() throws {
        // 只有少数字段：其余必须用默认值，不能变成 0 或空
        try Data(#"{"account":"2021001"}"#.utf8).write(to: file)
        let store = SettingsStore(directory: directory)
        XCTAssertEqual(store.current.account, "2021001")
        XCTAssertEqual(store.current.termWeeks, 16)
        XCTAssertEqual(store.current.periodTimes().count, defaultPeriodTimes().count)
    }

    // MARK: - 外部改动（备份恢复后）

    func testReloadPicksUpExternalChange() {
        let store = SettingsStore(directory: directory)
        store.update { $0.account = "旧账号" }

        // 模拟「备份恢复」：文件被直接覆盖
        var restored = AppSettings()
        restored.account = "恢复后的账号"
        XCTAssertTrue(JsonFileStore.write(restored, to: file))

        XCTAssertEqual(store.current.account, "旧账号", "内存里还是旧值")
        store.reload()
        XCTAssertEqual(store.current.account, "恢复后的账号", "reload 后应读到磁盘的新值")
    }

    // MARK: - 顺序写不会丢改动

    func testSequentialUpdatesAccumulate() {
        let store = SettingsStore(directory: directory)
        store.update { $0.account = "A" }
        store.update { $0.termWeeks = 20 }
        store.update { $0.showWeekend = false }

        let reopened = SettingsStore(directory: directory)
        XCTAssertEqual(reopened.current.account, "A", "前面的改动不能被后面的覆盖掉")
        XCTAssertEqual(reopened.current.termWeeks, 20)
        XCTAssertFalse(reopened.current.showWeekend)
    }
}
