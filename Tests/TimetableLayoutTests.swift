import CoreGraphics
import XCTest
@testable import SchedR

/// 课表网格几何：列宽、行高、越界夹取、同格重叠分列。
///
/// 这些断言对应真机上真实出现过的问题（表头与课程错位、节次列跑到中间、
/// 课程块互相压住），所以必须精确到数值，不能只写「不为空」。
final class TimetableLayoutTests: XCTestCase {

    private func course(
        _ name: String, day: Int, start: Int, end: Int
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "", teacher: "", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: Array(1...16), weeksText: "1-16周"
        )
    }

    private func layout(
        width: CGFloat = 390, days: Int = 7, rows: Int = 10
    ) -> TimetableLayout {
        TimetableLayout(
            size: CGSize(width: width, height: 0),
            days: days, rows: rows,
            headerHeight: 26, cellHeight: 64, timeColumnWidth: 36
        )
    }

    // MARK: - 列宽

    func testDayWidthFillsRemainingSpace() {
        let l = layout(width: 390, days: 7)
        // 390 - 36 - 2(gutter) = 352，除以 7
        XCTAssertEqual(l.dayWidth, 352.0 / 7.0, accuracy: 0.001)
        // 最后一列右边缘不能超出可视宽度
        let lastRight = l.x(forDay: 7) + l.dayWidth
        XCTAssertLessThanOrEqual(lastRight, 390 - 1, "最后一列不能溢出")
    }

    func testFiveDayLayoutIsWider() {
        let seven = layout(days: 7)
        let five = layout(days: 5)
        XCTAssertGreaterThan(five.dayWidth, seven.dayWidth)
    }

    func testColumnsDoNotOverlap() {
        let l = layout()
        for day in 1..<7 {
            let rightOfThis = l.x(forDay: day) + l.dayWidth
            XCTAssertLessThanOrEqual(rightOfThis, l.x(forDay: day + 1) + 0.001,
                                     "第 \(day) 天与第 \(day + 1) 天不应重叠")
        }
    }

    func testDayOneStartsAfterTimeColumn() {
        let l = layout()
        XCTAssertEqual(l.x(forDay: 1), l.timeColumnWidth, accuracy: 0.001,
                       "周一必须紧接在节次列右边，而不是压在上面")
    }

    // MARK: - 行

    func testRowOffsets() {
        let l = layout()
        XCTAssertEqual(l.y(forPeriod: 1), 26, accuracy: 0.001)
        XCTAssertEqual(l.y(forPeriod: 3), 26 + 2 * 64, accuracy: 0.001)
        XCTAssertEqual(l.totalHeight, 26 + 10 * 64, accuracy: 0.001)
    }

    // MARK: - 越界

    func testPeriodsBeyondRowsAreClamped() {
        let l = layout(rows: 10)
        let clamped = l.clampedPeriods(start: 9, end: 14)
        XCTAssertEqual(clamped?.start, 9)
        XCTAssertEqual(clamped?.end, 10, "超出的节次要夹到最后一节，不能画到网格外")
    }

    func testCompletelyOutOfRangeIsDropped() {
        XCTAssertNil(layout(rows: 10).clampedPeriods(start: 12, end: 14))
    }

    func testDayBeyondVisibleDaysIsNotDrawn() {
        let l = layout(days: 5)
        XCTAssertNil(l.rect(for: course("周六课", day: 6, start: 1, end: 2),
                            lane: 0, laneCount: 1))
    }

    // MARK: - 分列（重叠不再叠在一起）

    func testOverlappingCoursesGetSeparateLanes() {
        let lanes = TimetableLanes.resolve(
            [
                course("A", day: 2, start: 7, end: 8),
                course("B", day: 2, start: 7, end: 8),
            ],
            days: 7, rows: 10
        )
        XCTAssertEqual(lanes.count, 2)
        XCTAssertEqual(Set(lanes.map(\.lane)), [0, 1])
        XCTAssertEqual(Set(lanes.map(\.laneCount)), [2], "同一簇内列数必须一致")
    }

    func testNonOverlappingCoursesKeepFullWidth() {
        let lanes = TimetableLanes.resolve(
            [
                course("上午课", day: 1, start: 1, end: 2),
                course("下午课", day: 1, start: 5, end: 6),
            ],
            days: 7, rows: 10
        )
        XCTAssertEqual(lanes.map(\.laneCount), [1, 1])
    }

    func testThreeWayOverlapUsesThreeLanes() {
        let lanes = TimetableLanes.resolve(
            [
                course("A", day: 3, start: 1, end: 4),
                course("B", day: 3, start: 2, end: 3),
                course("C", day: 3, start: 3, end: 4),
            ],
            days: 7, rows: 10
        )
        XCTAssertEqual(lanes.count, 3)
        XCTAssertEqual(Set(lanes.map(\.laneCount)), [3])
        XCTAssertEqual(Set(lanes.map(\.lane)), [0, 1, 2])
    }

    func testLaneIsReusedAfterCourseEnds() {
        // A 占 1-2 节，B 从第 3 节开始：时间上不重叠，应复用第 0 列
        let lanes = TimetableLanes.resolve(
            [
                course("A", day: 4, start: 1, end: 2),
                course("B", day: 4, start: 3, end: 4),
            ],
            days: 7, rows: 10
        )
        XCTAssertEqual(lanes.map(\.lane), [0, 0])
        XCTAssertEqual(lanes.map(\.laneCount), [1, 1])
    }

    func testOverlapOnlyAffectsSameDay() {
        let lanes = TimetableLanes.resolve(
            [
                course("周一课", day: 1, start: 1, end: 2),
                course("周二课", day: 2, start: 1, end: 2),
            ],
            days: 7, rows: 10
        )
        XCTAssertEqual(lanes.map(\.laneCount), [1, 1], "不同天的课不该互相挤")
    }

    // MARK: - 分列后的矩形

    func testLaneRectsSplitColumnWidth() {
        let l = layout(days: 7, rows: 10)
        let first = l.rect(for: course("A", day: 2, start: 1, end: 2), lane: 0, laneCount: 2)
        let second = l.rect(for: course("B", day: 2, start: 1, end: 2), lane: 1, laneCount: 2)
        let a = try! XCTUnwrap(first)
        let b = try! XCTUnwrap(second)

        XCTAssertEqual(a.width, b.width, accuracy: 0.001, "同簇内两块等宽")
        XCTAssertLessThan(a.maxX, b.minX + 0.001, "两块不能重叠")
        XCTAssertGreaterThan(a.width, 1)
        // 两块合起来不能超过该列宽度
        XCTAssertLessThanOrEqual(b.maxX, l.x(forDay: 2) + l.dayWidth + 0.001)
    }

    func testCourseRectRespectsSpan() {
        let l = layout(rows: 10)
        let rect = try! XCTUnwrap(
            l.rect(for: course("三节连上", day: 1, start: 2, end: 4), lane: 0, laneCount: 1)
        )
        XCTAssertEqual(rect.minY, l.y(forPeriod: 2) + 1, accuracy: 0.001)
        XCTAssertEqual(rect.height, 3 * 64 - 2, accuracy: 0.001)
    }
}
