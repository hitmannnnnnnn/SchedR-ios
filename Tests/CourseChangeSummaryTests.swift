import XCTest
@testable import SchedR

/// 课表异动的展示口径：只显示最近一批、排序稳定、超过 72 小时不再打扰。
final class CourseChangeSummaryTests: XCTestCase {

    private func change(
        _ type: String, _ course: String, detail: String = "", at: Int64
    ) -> CourseChange {
        CourseChange(type: type, course: course, detail: detail, detectedAt: at)
    }

    private func now(_ msFromEpoch: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(msFromEpoch) / 1000)
    }

    // MARK: - 只取最近一批

    func testLatestKeepsOnlyNewestBatch() {
        let changes = [
            change(ChangeType.changed, "高数", at: 1_000),
            change(ChangeType.added, "英语", at: 9_000),
            change(ChangeType.removed, "体育", at: 9_000),
        ]
        let items = CourseChangeSummary.latest(changes)
        XCTAssertEqual(items.count, 2, "只显示最近一次同步的那批")
        XCTAssertEqual(Set(items.map(\.detectedAt)), [9_000])
    }

    func testEmptyInputYieldsNilSection() {
        XCTAssertNil(CourseChangeSummary.section(from: []))
        XCTAssertTrue(CourseChangeSummary.latest([]).isEmpty)
    }

    // MARK: - 排序

    func testOrderIsStableAndTypeFirst() {
        let changes = [
            change(ChangeType.removed, "A课", at: 5_000),
            change(ChangeType.added, "C课", at: 5_000),
            change(ChangeType.changed, "B课", at: 5_000),
            change(ChangeType.added, "A课", at: 5_000),
        ]
        let items = CourseChangeSummary.latest(changes)
        // 新增 → 调整 → 取消；同类型内按课名
        XCTAssertEqual(items.map(\.course), ["A课", "C课", "B课", "A课"])
        XCTAssertEqual(items.map(\.type), [
            ChangeType.added, ChangeType.added, ChangeType.changed, ChangeType.removed,
        ])
    }

    // MARK: - 标题与新鲜度

    func testSectionTitleCounts() {
        let section = CourseChangeSummary.section(from: [
            change(ChangeType.added, "英语", at: 7_000),
            change(ChangeType.removed, "体育", at: 7_000),
        ])
        XCTAssertEqual(section?.title, "课表有 2 处变动")
        XCTAssertEqual(section?.latestDetectedAt, 7_000)
    }

    func testFreshnessWindow() {
        let base: Int64 = 1_766_000_000_000
        XCTAssertTrue(CourseChangeSummary.isFresh(base, now: now(base)))
        // 71 小时：还算新鲜
        XCTAssertTrue(CourseChangeSummary.isFresh(
            base, now: now(base + 71 * 3600 * 1000)))
        // 73 小时：不再打扰
        XCTAssertFalse(CourseChangeSummary.isFresh(
            base, now: now(base + 73 * 3600 * 1000)))
    }

    func testZeroTimestampIsNotFresh() {
        XCTAssertFalse(CourseChangeSummary.isFresh(0), "没有时间戳的老数据不该弹横幅")
    }

    // MARK: - 相对时间文案

    func testAgoText() {
        let base: Int64 = 1_766_000_000_000
        XCTAssertEqual(CourseChangeSummary.agoText(base, now: now(base + 30 * 1000)), "刚刚")
        XCTAssertEqual(CourseChangeSummary.agoText(base, now: now(base + 8 * 60 * 1000)), "8 分钟前")
        XCTAssertEqual(CourseChangeSummary.agoText(base, now: now(base + 3 * 3600 * 1000)), "3 小时前")
        XCTAssertEqual(CourseChangeSummary.agoText(base, now: now(base + 50 * 3600 * 1000)), "2 天前")
    }

    func testAgoTextForZeroTimestamp() {
        XCTAssertEqual(CourseChangeSummary.agoText(0), "")
    }

    // MARK: - 类型标签

    func testTypeLabels() {
        XCTAssertEqual(CourseChangeSummary.label(ChangeType.added), "新增")
        XCTAssertEqual(CourseChangeSummary.label(ChangeType.changed), "调整")
        XCTAssertEqual(CourseChangeSummary.label(ChangeType.removed), "取消")
        XCTAssertEqual(CourseChangeSummary.label("未知类型"), "调整", "未知类型按调整处理")

        XCTAssertEqual(CourseChangeSummary.symbol(ChangeType.added), "plus.circle")
        XCTAssertEqual(CourseChangeSummary.symbol(ChangeType.removed), "minus.circle")
        XCTAssertEqual(CourseChangeSummary.symbol("未知"), "arrow.triangle.swap")
    }

    // MARK: - 未来时间不会算出负数

    func testFutureTimestampDoesNotProduceNegativeMinutes() {
        let nowMs: Int64 = 1_766_000_000_000
        let future = nowMs + 60_000
        XCTAssertEqual(CourseChangeSummary.agoText(future, now: now(nowMs)), "刚刚")
    }
}
