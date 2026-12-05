import XCTest
@testable import SchedR

/// 本地 JSON 存储。
///
/// 所有设置、缓存、笔记、好友都走这两个薄封装，所以它的行为决定了
/// 「文件损坏时是崩、是空、还是给半个数据」。
final class JsonFileStoreTests: XCTestCase {

    private struct Sample: Codable, Equatable {
        var name: String
        var count: Int
        var tags: [String]
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-json-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var file: URL { directory.appendingPathComponent("sample.json") }

    // MARK: - 读写

    func testWriteThenRead() throws {
        let value = Sample(name: "高等数学", count: 3, tags: ["必修", "考试"])
        XCTAssertTrue(JsonFileStore.write(value, to: file))
        XCTAssertEqual(JsonFileStore.read(Sample.self, from: file), value)
    }

    func testReadMissingFileReturnsNil() {
        XCTAssertNil(JsonFileStore.read(Sample.self, from: file))
    }

    func testReadCorruptFileReturnsNil() throws {
        try Data("这不是 JSON".utf8).write(to: file)
        XCTAssertNil(JsonFileStore.read(Sample.self, from: file),
                     "损坏时返回 nil，而不是崩或给半个对象")
    }

    func testReadTruncatedJSONReturnsNil() throws {
        try Data(#"{"name":"x","count":"#.utf8).write(to: file)
        XCTAssertNil(JsonFileStore.read(Sample.self, from: file))
    }

    func testWriteCreatesIntermediateDirectories() throws {
        let nested = directory
            .appendingPathComponent("a/b/c", isDirectory: true)
            .appendingPathComponent("deep.json")
        XCTAssertTrue(JsonFileStore.write(Sample(name: "x", count: 1, tags: []), to: nested))
        XCTAssertNotNil(JsonFileStore.read(Sample.self, from: nested))
    }

    func testOverwriteReplacesContent() throws {
        JsonFileStore.write(Sample(name: "旧", count: 1, tags: []), to: file)
        JsonFileStore.write(Sample(name: "新", count: 2, tags: ["a"]), to: file)
        let loaded = JsonFileStore.read(Sample.self, from: file)
        XCTAssertEqual(loaded?.name, "新")
        XCTAssertEqual(loaded?.tags, ["a"])
    }

    func testRemove() {
        JsonFileStore.write(Sample(name: "x", count: 1, tags: []), to: file)
        JsonFileStore.remove(file)
        XCTAssertNil(JsonFileStore.read(Sample.self, from: file))
        // 再删一次不该崩
        JsonFileStore.remove(file)
    }

    // MARK: - 编码格式

    func testEncoderDoesNotPrettyPrint() throws {
        // 与 Android 的 kotlinx.serialization 默认对齐：紧凑、不格式化
        JsonFileStore.write(Sample(name: "x", count: 1, tags: []), to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("\n"), "不应带换行缩进")
    }

    func testChineseIsNotEscaped() throws {
        JsonFileStore.write(Sample(name: "高等数学", count: 1, tags: []), to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("高等数学"), "中文应以 UTF-8 原样写入，方便排查")
    }

    // MARK: - AppPaths

    func testEnsureCreatesDirectory() {
        let target = directory.appendingPathComponent("ensure/me", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        AppPaths.ensure(target)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testAppPathsAreDistinctSubdirectories() {
        // 这几个目录不能互相嵌套或重名，否则会把 cookie 和笔记混在一起
        let paths = [
            AppPaths.container,
            AppPaths.noteImages,
            AppPaths.pythonCookies,
        ].map(\.standardizedFileURL.path)
        XCTAssertEqual(paths.count, Set(paths).count, "路径不能重复")
        XCTAssertTrue(AppPaths.noteImages.path.hasPrefix(AppPaths.container.path))
        XCTAssertTrue(AppPaths.pythonCookies.path.hasPrefix(AppPaths.container.path))
    }

    func testAppGroupIdentifierIsStable() {
        // 小组件与主 App 靠这个字符串共享容器，改动会让小组件读不到数据
        XCTAssertEqual(AppPaths.appGroupID, "group.com.schedr.app")
    }
}
