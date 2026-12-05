import XCTest
@testable import SchedR

/// 学校预设。
///
/// 这组测试主要是防一类**运行时崩溃**：预设数组变短后，代码里写死的
/// `schoolPresets[1]` 会在视图初始化时直接越界 —— 编译能过、CI 也能过，
/// 只有真机点进去才崩。
final class SchoolPresetTests: XCTestCase {

    func testPresetsAreNotEmpty() {
        XCTAssertFalse(schoolPresets.isEmpty, "至少要有默认学校，否则登录页取不到地址")
    }

    func testFirstPresetIsTianjinTech() {
        XCTAssertEqual(schoolPresets.first?.baseUrl, SchedRDefaults.urpBaseURL)
        XCTAssertEqual(schoolPresets.first?.short, "URP")
    }

    func testPresetsHaveUniqueBaseURLs() {
        let urls = schoolPresets.map(\.baseUrl)
        XCTAssertEqual(urls.count, Set(urls).count, "两个学校不能共用一个入口地址")
    }

    func testEveryPresetHasNameAndNote() {
        for preset in schoolPresets {
            XCTAssertFalse(preset.name.isEmpty)
            XCTAssertFalse(preset.note.isEmpty)
            XCTAssertFalse(preset.baseUrl.isEmpty)
        }
    }

    func testDefaultBaseURLMatchesFirstPreset() {
        // 兜底常量必须与预设一致，否则「预设为空时」的回落会指向别处
        XCTAssertEqual(SchedRDefaults.defaultBaseURL, schoolPresets.first?.baseUrl)
    }
}
