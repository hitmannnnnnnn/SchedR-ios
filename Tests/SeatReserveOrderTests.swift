import XCTest
@testable import SchedR

/// 我的预约：排序与折叠。
///
/// 用户要求「只显示最近的两条，其他折叠，并给一个查看更多历史预约记录的入口」，
/// 所以「最近」的定义必须固定下来：先比预约开始时间，再比创建时间。
final class SeatReserveOrderTests: XCTestCase {

    private struct Item {
        var id: String
        var startMs: Int64
        var createMs: Int64
    }

    private func make(_ id: String, start: Int64, created: Int64 = 0) -> Item {
        Item(id: id, startMs: start, createMs: created)
    }

    private func sorted(_ items: [Item]) -> [String] {
        SeatReserveOrder.sorted(items, start: \.startMs, created: \.createMs).map(\.id)
    }

    func testSortsByStartDescending() {
        let items = [make("a", start: 100), make("b", start: 300), make("c", start: 200)]
        XCTAssertEqual(sorted(items), ["b", "c", "a"])
    }

    /// 开始时间相同时，后创建的排前面
    func testTieBreaksByCreated() {
        let items = [
            make("old", start: 200, created: 10),
            make("new", start: 200, created: 99),
        ]
        XCTAssertEqual(sorted(items), ["new", "old"])
    }

    func testStableForIdenticalKeys() {
        let items = [make("a", start: 5, created: 1), make("b", start: 5, created: 1)]
        XCTAssertEqual(Set(sorted(items)), ["a", "b"])
    }

    // MARK: - 折叠

    func testCollapsedShowsOnlyTwo() {
        let items = ["1", "2", "3", "4"].map { make($0, start: Int64($0) ?? 0) }
        XCTAssertEqual(SeatReserveOrder.visible(items, expanded: false, limit: 2).count, 2)
    }

    func testExpandedShowsAll() {
        let items = ["1", "2", "3", "4"].map { make($0, start: 1) }
        XCTAssertEqual(SeatReserveOrder.visible(items, expanded: true, limit: 2).count, 4)
    }

    /// 不超过两条时不折叠，也就不该出现「查看更多」
    func testTwoOrFewerStayWhole() {
        let two = ["1", "2"].map { make($0, start: 1) }
        XCTAssertEqual(SeatReserveOrder.visible(two, expanded: false, limit: 2).count, 2)
        XCTAssertEqual(SeatReserveOrder.hiddenCount(two, expanded: false, limit: 2), 0)
    }

    func testHiddenCount() {
        let items = ["1", "2", "3", "4", "5"].map { make($0, start: 1) }
        XCTAssertEqual(SeatReserveOrder.hiddenCount(items, expanded: false, limit: 2), 3)
        XCTAssertEqual(SeatReserveOrder.hiddenCount(items, expanded: true, limit: 2), 0)
    }

    func testEmptyStaysEmpty() {
        let items: [Item] = []
        XCTAssertTrue(SeatReserveOrder.visible(items, expanded: false, limit: 2).isEmpty)
        XCTAssertEqual(SeatReserveOrder.hiddenCount(items, expanded: false, limit: 2), 0)
    }
}
