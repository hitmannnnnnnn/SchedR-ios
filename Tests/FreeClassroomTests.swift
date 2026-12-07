import XCTest
@testable import SchedR

/// 空闲教室解析 + 首页日期换算。
///
/// 说明：这里的 JSON 是**按 Python 侧 `fetch_free_classroom` 的输出格式构造**的，
/// 只用来验证 Swift 这一侧的解析与降级逻辑。真实教务返回长什么样，
/// 要等真机跑一次才知道；所以解析器对缺字段一律宽容，且绝不把「解析失败」显示成「没有教室」。
final class FreeClassroomTests: XCTestCase {

    private func parse(_ raw: String) -> FreeClassroomRepository.Page {
        FreeClassroomRepository.parse(raw)
    }

    // MARK: - 成功形态

    func testParsesRowsColumnsAndBuildings() {
        let raw = """
        {
          "ok": true,
          "columns": ["1-2节", "3-4节", "5-6节"],
          "rows": [
            {"room": "西-204", "building": "西大楼", "cells": ["高等数学", "", "空闲"]},
            {"room": "西-205", "building": "西大楼", "cells": ["", "大学英语", ""]}
          ],
          "buildings": [
            {"value": "", "name": "全部教学楼"},
            {"value": "2_11", "name": "西大楼"}
          ],
          "building_field": "teaNum",
          "diag": {"menu_total": 42}
        }
        """
        let page = parse(raw)
        XCTAssertTrue(page.ok)
        XCTAssertEqual(page.columns.count, 3)
        XCTAssertEqual(page.rows.count, 2)
        XCTAssertEqual(page.rows[0].room, "西-204")
        XCTAssertEqual(page.rows[0].building, "西大楼")
        XCTAssertEqual(page.rows[0].occupied, [true, false, false])
        XCTAssertEqual(page.rows[1].occupied, [false, true, false])
        XCTAssertEqual(page.buildings.count, 2)
        XCTAssertEqual(page.buildings[1].value, "2_11")
        XCTAssertEqual(page.buildings[1].label, "西大楼")
        XCTAssertEqual(page.buildingField, "teaNum")
        XCTAssertFalse(page.diagnostics.isEmpty)
        XCTAssertFalse(page.needsLogin)
    }

    func testBuildingsLabelFallsBackToValue() {
        let raw = """
        {"ok": true, "buildings": [{"value": "2_11", "name": ""}]}
        """
        let page = parse(raw)
        XCTAssertEqual(page.buildings.first?.label, "2_11")
    }

    // MARK: - 失败形态（重点：不能伪装成「没有教室」）

    func testSuccessWithoutRowsIsFlaggedNotSilent() {
        let raw = """
        {"ok": true, "columns": [], "rows": []}
        """
        let page = parse(raw)
        XCTAssertTrue(page.ok)
        XCTAssertTrue(page.rows.isEmpty)
        XCTAssertFalse(page.note.isEmpty, "解析不到行必须给出说明，不能显示成空表")
    }

    func testFailureKeepsNoteAndDiagnostics() {
        let raw = """
        {
          "ok": false,
          "note": "没找到空闲教室入口页（候选路径都没打开）",
          "diag": {"tried": [{"path": "/student/x", "error": "502"}], "posts": []}
        }
        """
        let page = parse(raw)
        XCTAssertFalse(page.ok)
        XCTAssertTrue(page.note.contains("入口页"))
        XCTAssertTrue(page.diagnostics.contains("/student/x"))
        XCTAssertTrue(page.rows.isEmpty)
    }

    func testNonJSONIsReportedNotCrashed() {
        let page = parse("<!DOCTYPE html><html>404</html>")
        XCTAssertFalse(page.ok)
        XCTAssertFalse(page.note.isEmpty)
        XCTAssertEqual(page.rows.count, 0)
    }

    // MARK: - 单元格判定

    func testIsFreeMatchesPythonRules() {
        XCTAssertTrue(FreeClassroomRepository.isFree(""))
        XCTAssertTrue(FreeClassroomRepository.isFree("   "))
        XCTAssertTrue(FreeClassroomRepository.isFree("空闲"))
        XCTAssertTrue(FreeClassroomRepository.isFree("-"))
        XCTAssertTrue(FreeClassroomRepository.isFree("—"))
        XCTAssertTrue(FreeClassroomRepository.isFree("无"))
        XCTAssertFalse(FreeClassroomRepository.isFree("高等数学"))
        // 前后空白要吃掉，但内容仍算空闲
        XCTAssertTrue(FreeClassroomRepository.isFree(" 空闲 "))
    }

    // MARK: - 首页工具

    func testMondayBasedWeekday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        // 2026-12-07 是周一，2026-12-13 是周日
        let monday = date(2026, 12, 7, 12, calendar)
        let sunday = date(2026, 12, 13, 12, calendar)
        XCTAssertEqual(HomeView.mondayBasedWeekday(monday, calendar: calendar), 1)
        XCTAssertEqual(HomeView.mondayBasedWeekday(sunday, calendar: calendar), 7)
    }

    func testDayLineShowsMonthDayAndWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let monday = date(2026, 12, 7, 12, calendar)
        let line = HomeView.dayLine(monday, week: 15)
        // dayLine 内部用 Calendar.current 取月日，这里只断言与星期/周次相关的部分
        XCTAssertTrue(line.contains("周一"), line)
        XCTAssertTrue(line.contains("第 15 周"), line)
        XCTAssertFalse(HomeView.dayLine(monday, week: 0).contains("第 0 周"))
    }

    func testDayTextFormatsMillis() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let day = date(2026, 12, 7, 10, calendar)
        let millis = Int64(day.timeIntervalSince1970 * 1000)
        XCTAssertEqual(HomeView.dayText(millis), "2026-12-07")
    }

    // MARK: - 工具

    private func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ calendar: Calendar
    ) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components)!
    }
}
