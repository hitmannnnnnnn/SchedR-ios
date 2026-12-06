import XCTest
@testable import SchedR

/// 启动自检的汇总与报告格式。
///
/// 侧载到真机后如果 Python 起不来，用户唯一能提供给我的就是这份报告，
/// 所以格式必须是「一眼能看出哪一项失败了」。
final class SelfCheckTests: XCTestCase {

    private func item(
        _ id: String, _ status: SelfCheckItem.Status, detail: String = ""
    ) -> SelfCheckItem {
        SelfCheckItem(id: id, title: id, status: status, detail: detail)
    }

    // MARK: - 汇总

    func testSummaryCountsEachStatus() {
        let items = [
            item("a", .ok), item("b", .ok), item("c", .warning), item("d", .failed),
        ]
        let summary = SelfCheck.summary(items)
        XCTAssertTrue(summary.contains("4 项检查"))
        XCTAssertTrue(summary.contains("2 正常"))
        XCTAssertTrue(summary.contains("1 注意"))
        XCTAssertTrue(summary.contains("1 失败"))
    }

    func testSummaryOmitsZeroCategories() {
        let summary = SelfCheck.summary([item("a", .ok), item("b", .ok)])
        XCTAssertTrue(summary.contains("2 正常"))
        XCTAssertFalse(summary.contains("注意"))
        XCTAssertFalse(summary.contains("失败"))
    }

    func testSummaryOfEmptyList() {
        XCTAssertEqual(SelfCheck.summary([]), "还没有检查结果")
    }

    func testBlockingFailureDetection() {
        XCTAssertFalse(SelfCheck.hasBlockingFailure([item("a", .ok), item("b", .warning)]))
        XCTAssertTrue(SelfCheck.hasBlockingFailure([item("a", .ok), item("b", .failed)]))
    }

    // MARK: - 报告

    func testReportContainsHeaderAndItems() {
        let date = Date(timeIntervalSince1970: 1_766_000_000)
        let report = SelfCheck.report(
            [
                SelfCheckItem(id: "python", title: "内嵌 Python", status: .ok,
                              detail: "3.12.8 / arm64 / ios"),
                SelfCheckItem(id: "container", title: "数据目录可写", status: .failed,
                              detail: "写入失败：磁盘已满"),
            ],
            appVersion: "2.1.64 (220)",
            now: date
        )
        XCTAssertTrue(report.contains("SchedR 自检报告"))
        XCTAssertTrue(report.contains("2.1.64 (220)"))
        XCTAssertTrue(report.contains("[正常] 内嵌 Python"))
        XCTAssertTrue(report.contains("3.12.8 / arm64 / ios"))
        XCTAssertTrue(report.contains("[失败] 数据目录可写"))
        XCTAssertTrue(report.contains("写入失败：磁盘已满"))
        XCTAssertTrue(report.contains("2 项检查"))
    }

    /// 多行明细要缩进对齐，否则报告读起来一团乱
    func testReportIndentsMultilineDetail() {
        let report = SelfCheck.report(
            [SelfCheckItem(id: "x", title: "多行", status: .warning,
                           detail: "第一行\n第二行")],
            appVersion: "test"
        )
        XCTAssertTrue(report.contains("    第一行\n    第二行"))
    }

    // MARK: - App Group 判定

    func testAppGroupUnavailableIsWarningNotFailure() {
        let item = SelfCheck.appGroup(nil)
        XCTAssertEqual(item.status, .warning, "侧载时 App Group 不可用是预期行为，不该判为失败")
        XCTAssertTrue(item.detail.contains("小组件"), "要说明影响范围")
        XCTAssertTrue(item.detail.contains("App Group"))
    }

    func testAppGroupAvailableIsOk() {
        let url = URL(fileURLWithPath: "/tmp/group")
        let item = SelfCheck.appGroup(url)
        XCTAssertEqual(item.status, .ok)
        XCTAssertTrue(item.detail.contains("/tmp/group"))
    }

    // MARK: - 数据目录可写

    func testWritableContainerSucceeds() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("selfcheck-\(UUID().uuidString)")
        let item = SelfCheck.writableContainer(dir)
        XCTAssertEqual(item.status, .ok)
        // 探针文件必须被清掉，不能留垃圾
        let leftovers = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        )) ?? []
        XCTAssertTrue(leftovers.isEmpty, "自检不该留下探针文件")
    }

    func testWritableContainerFailsWhenPathIsAFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("selfcheck-file-\(UUID().uuidString)")
        try Data("占位".utf8).write(to: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let item = SelfCheck.writableContainer(dir)
        XCTAssertEqual(item.status, .failed)
        XCTAssertTrue(item.detail.contains("写入失败"))
    }
}
