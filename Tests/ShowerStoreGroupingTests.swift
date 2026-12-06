import XCTest
@testable import SchedR

/// 澡堂列表的分组与数字排序。
///
/// 45 个澡堂平铺无法选择，必须按区片分组、组内按楼栋数字排 ——
/// 字符串排序会把「西 10」排到「西 2」前面，这是用户最容易察觉的错。
final class ShowerStoreGroupingTests: XCTestCase {

    private func store(_ name: String, free: Int = 0) -> UJingModels.ShowerStore {
        UJingModels.ShowerStore(
            id: name, name: name, businessStart: "15:30", businessEnd: "22:30",
            free: free, busy: 0, fault: 0, serviceSubjectID: 38057
        )
    }

    // MARK: - 区片

    func testAreaFromFirstCharacter() {
        XCTAssertEqual(ShowerStoreGrouping.area(of: "东 8-2-1"), "东")
        XCTAssertEqual(ShowerStoreGrouping.area(of: "西 7-2"), "西")
        XCTAssertEqual(ShowerStoreGrouping.area(of: "北 4-1"), "北")
        XCTAssertEqual(ShowerStoreGrouping.area(of: "南区 3-1"), "南")
        XCTAssertEqual(ShowerStoreGrouping.area(of: "A 栋 1-1"), "其他")
        XCTAssertEqual(ShowerStoreGrouping.area(of: ""), "其他")
    }

    // MARK: - 数字提取

    func testNumbersExtraction() {
        XCTAssertEqual(ShowerStoreGrouping.numbers(in: "东 8-2-1"), [8, 2, 1])
        XCTAssertEqual(ShowerStoreGrouping.numbers(in: "北 4-1"), [4, 1])
        XCTAssertEqual(ShowerStoreGrouping.numbers(in: "西 10-3"), [10, 3])
        XCTAssertEqual(ShowerStoreGrouping.numbers(in: "无名"), [])
    }

    // MARK: - 排序

    func testNumericOrderNotLexical() {
        let list = [store("西 10-3"), store("西 2-1"), store("西 1-2")]
        let sections = ShowerStoreGrouping.sections(list)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].stores.map(\.name), ["西 1-2", "西 2-1", "西 10-3"])
    }

    func testDeeperNumbersBreakTies() {
        let list = [store("东 8-10-1"), store("东 8-2-5"), store("东 8-2-1")]
        let names = ShowerStoreGrouping.sections(list)[0].stores.map(\.name)
        XCTAssertEqual(names, ["东 8-2-1", "东 8-2-5", "东 8-10-1"])
    }

    // MARK: - 分组

    func testSectionsFollowCampusOrder() {
        let list = [
            store("北 1-1"), store("东 1-1"), store("中 1-1"), store("西 1-1"), store("南 1-1"),
        ]
        let titles = ShowerStoreGrouping.sections(list).map(\.title)
        XCTAssertEqual(titles, ["东", "西", "南", "北", "中"])
    }

    func testUnknownAreaGoesLast() {
        let list = [store("A 栋 1-1"), store("东 1-1")]
        let titles = ShowerStoreGrouping.sections(list).map(\.title)
        XCTAssertEqual(titles, ["东", "其他"], "认不出区片的应排在最后")
    }

    func testEmptyInput() {
        XCTAssertTrue(ShowerStoreGrouping.sections([]).isEmpty)
    }

    // MARK: - 文案

    func testFreeTextHandlesUnknown() {
        XCTAssertEqual(ShowerStoreGrouping.freeText(store("东 1-1", free: 12)), "空闲 12")
        XCTAssertEqual(ShowerStoreGrouping.freeText(store("东 1-1", free: -1)), "空闲未知")
    }
}
