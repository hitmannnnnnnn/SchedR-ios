import XCTest
@testable import SchedR

/// 空闲教室：解析 + 按教室汇总 + 首页日期换算。
///
/// 说明：这里的 JSON 是**按 Python 侧 `fetch_free_classroom` 现在的输出格式构造**的
/// （真机截图确认教务给的是「节次 → 一串空闲教室(容量)」）。只验证 Swift 这一侧，
/// 解析器对缺字段一律宽容，且绝不把「解析失败」显示成「没有教室」。
final class FreeClassroomTests: XCTestCase {

    private func parse(_ raw: String) throws -> FreeClassroom.Page {
        try FreeClassroomRepository.parse(raw)
    }

    // MARK: - 成功形态

    func testParsesSectionsAndBuildings() throws {
        let raw = """
        {
          "ok": true,
          "buildings": [
            {"name": "机械学院楼", "value": "2_1"},
            {"name": "第二公共教学楼", "value": "2_3"}
          ],
          "sections": [
            {"period": 7, "label": "第7节", "time": "16:00-16:45",
             "rooms": [{"room": "C419", "capacity": 84}, {"room": "C417", "capacity": 84}]},
            {"period": 8, "label": "第8节", "time": "16:55-17:40",
             "rooms": [{"room": "D103", "capacity": 250}]}
          ],
          "payload": {"building": "2_3", "date": "2026-12-07"}
        }
        """
        let page = try parse(raw)
        XCTAssertEqual(page.sections.count, 2)
        XCTAssertEqual(page.sections[0].period, 7)
        XCTAssertEqual(page.sections[0].title, "第7节  16:00-16:45")
        XCTAssertEqual(page.sections[0].rooms.map(\.room), ["C417", "C419"])
        XCTAssertEqual(page.sections[0].rooms[0].capacity, 84)
        XCTAssertEqual(page.buildings.count, 2)
        XCTAssertEqual(page.buildings[1].value, "2_3")
        XCTAssertFalse(page.needsLogin)
        XCTAssertEqual(page.periods, [7, 8])
    }

    func testRoomRowsInvertSections() throws {
        let raw = """
        {"ok": true, "sections": [
          {"period": 7, "label": "第7节", "rooms": [{"room": "C419", "capacity": 84}, {"room": "D103", "capacity": 250}]},
          {"period": 8, "label": "第8节", "rooms": [{"room": "C419", "capacity": 84}]}
        ]}
        """
        let page = try parse(raw)
        let rows = page.roomRows
        XCTAssertEqual(rows.map(\.room), ["C419", "D103"])
        XCTAssertEqual(rows[0].periods, [7, 8])
        XCTAssertTrue(rows[0].isFree(8))
        XCTAssertFalse(rows[0].isFree(9))
        XCTAssertEqual(rows[1].periods, [7])
        XCTAssertEqual(page.totalRooms, 2)
    }

    // MARK: - 失败形态（重点：不能伪装成「没有教室」）

    func testSuccessWithoutSectionsIsFlagged() throws {
        let page = try parse(#"{"ok": true, "sections": []}"#)
        XCTAssertTrue(page.sections.isEmpty)
        XCTAssertFalse(page.note.isEmpty, "解析不到数据必须给出说明，不能显示成空表")
    }

    func testFailureKeepsNoteAndDiagnostics() throws {
        let raw = """
        {"ok": false, "note": "页面打开了，但没有解析到「节次 → 空闲教室」的行",
         "diag": {"tried": [{"params": {"date": "2026-12-07"}, "status": 200, "len": 39000}]}}
        """
        let page = try parse(raw)
        XCTAssertTrue(page.note.contains("没有解析到"))
        XCTAssertTrue(page.diagnostics.contains("2026-12-07"))
        XCTAssertTrue(page.sections.isEmpty)
    }

    func testNonJSONThrowsInsteadOfEmptyTable() {
        XCTAssertThrowsError(try FreeClassroomRepository.parse("<!DOCTYPE html><html>502</html>"))
    }

    // MARK: - 教室号排序

    func testRoomOrderIsNatural() {
        let rooms = ["C10", "C2", "A101", "D9"]
        let sorted = rooms.sorted { FreeClassroom.naturalLess($0, $1) }
        XCTAssertEqual(sorted, ["A101", "C2", "C10", "D9"], sorted.joined(separator: ","))
    }

    func testMixedRoomNumbersKeepEachNumericPart() {
        XCTAssertEqual(["103", "101", "102"].sorted(by: FreeClassroom.naturalLess),
                       ["101", "102", "103"])
        XCTAssertEqual(["4F111", "4F20", "4F3", "A10", "A2"].sorted(by: FreeClassroom.naturalLess),
                       ["4F3", "4F20", "4F111", "A2", "A10"])
    }

    func testSameRoomNumberInDifferentBuildingsStaysSeparate() throws {
        // 合成桥接记录：不同楼栋的101不能合并空闲节次。
        let raw = """
        {"ok":true,"sections":[
          {"period":1,"rooms":[{"room":"101","capacity":30,"building":"02|03","building_name":"合成甲楼","campus":"02"}]},
          {"period":2,"rooms":[{"room":"101","capacity":40,"building":"02|20","building_name":"合成乙楼","campus":"02"}]}
        ]}
        """
        let page = try parse(raw)
        XCTAssertEqual(page.roomRows.count, 2)
        XCTAssertEqual(Set(page.roomRows.map(\.id)).count, 2)
        XCTAssertEqual(page.roomRows.first { $0.building == "02|03" }?.periods, [1])
        XCTAssertEqual(page.buildingOptions.map(\.value), ["02|03", "02|20"])
    }

    func testServerRoomNumbersDetermineOrderAndIdentity() throws {
        // 合成同名实验室：使用真实协议的编号字段区分和排序。
        let raw = """
        {"ok":true,"sections":[{"period":1,"rooms":[
          {"room":"合成实验室","room_number":"103","capacity":30,"building":"02|03","building_name":"合成楼","campus":"02"},
          {"room":"合成实验室","room_number":"101","capacity":30,"building":"02|03","building_name":"合成楼","campus":"02"},
          {"room":"合成实验室","room_number":"102","capacity":30,"building":"02|03","building_name":"合成楼","campus":"02"}
        ]}]}
        """
        let page = try parse(raw)
        XCTAssertEqual(page.roomRows.map(\.number), ["101", "102", "103"])
        XCTAssertEqual(page.sections[0].rooms.map(\.number), ["101", "102", "103"])
        XCTAssertEqual(Set(page.roomRows.map(\.id)).count, 3)
    }

    func testSelectedDateUsesConfiguredTermStart() {
        // 合成校历：验证周次随所选日期自动换周。
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var settings = AppSettings()
        settings.termStartEpochDay = EpochDay.day(from: date(2026, 8, 31, 0, calendar), calendar: calendar)
        settings.termStartXnm = 2026
        settings.termStartTerm = 1
        let start = settings.termStart(for: TermSpec(xnm: 2026, term: 1), calendar: calendar)
        XCTAssertEqual(TermCalculator.weekOf(termStart: start, today: date(2026, 12, 13, 12, calendar), calendar: calendar), 15)
        XCTAssertEqual(TermCalculator.weekOf(termStart: start, today: date(2026, 12, 14, 12, calendar), calendar: calendar), 16)
    }

    @MainActor
    func testOnlySuccessfulLoginSyncTriggersQueryRefresh() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AppModel(settingsStore: SettingsStore(directory: directory),
                             cache: ScheduleCache(directory: directory))
        // 合成验证码前的状态变化，空闲状态不能当作登录完成。
        model.phase = .syncing("合成登录过程")
        model.phase = .idle
        XCTAssertEqual(model.sessionRevision, 0)
        model.apply(.failure("合成登录失败"))
        XCTAssertEqual(model.sessionRevision, 0)
        model.apply(.success(CachedSchedule(xnm: 2026, term: 1)))
        XCTAssertEqual(model.sessionRevision, 1)
    }

    func testDefaultBuildingUsesFirstNumberAndPreservesValidSelection() {
        // 合成楼栋目录，验证默认值及切校区不串楼。
        let options = [FreeClassroom.Building(name: "合成十号", value: "02|10", campus: "02"),
                       FreeClassroom.Building(name: "合成二号", value: "02|02", campus: "02"),
                       FreeClassroom.Building(name: "合成西区", value: "01|51", campus: "01")]
        XCTAssertEqual(FreeClassroom.selectedBuilding(in: options, campus: "02", current: ""), "02|02")
        XCTAssertEqual(FreeClassroom.selectedBuilding(in: options, campus: "02", current: "02|10"), "02|10")
        XCTAssertEqual(FreeClassroom.selectedBuilding(in: options, campus: "01", current: "02|10"), "01|51")
    }

    func testSameBuildingSameNameDifferentCapacityHasSeparateIdentity() {
        // 合成重名教室，容量不同不得合并节次。
        let page = FreeClassroom.Page(sections: [
            FreeClassroom.Section(period: 1, label: "", time: "", rooms: [
                FreeClassroom.Entry(room: "合成教室", capacity: 60, building: "02|03")]),
            FreeClassroom.Section(period: 2, label: "", time: "", rooms: [
                FreeClassroom.Entry(room: "合成教室", capacity: 120, building: "02|03")])])
        XCTAssertEqual(page.roomRows.count, 2)
        XCTAssertEqual(Set(page.roomRows.map(\.id)).count, 2)
        XCTAssertTrue(page.roomRows.allSatisfy { $0.periods.count == 1 })
    }

    // MARK: - 首页工具

    func testMondayBasedWeekday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let monday = date(2026, 12, 7, 12, calendar)
        let sunday = date(2026, 12, 13, 12, calendar)
        XCTAssertEqual(HomeView.mondayBasedWeekday(monday, calendar: calendar), 1)
        XCTAssertEqual(HomeView.mondayBasedWeekday(sunday, calendar: calendar), 7)
    }

    func testDayLineShowsWeekdayAndWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let monday = date(2026, 12, 7, 12, calendar)
        let line = HomeView.dayLine(monday, week: 15)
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

    /// 解析失败时要能分清「教务没下发数据」和「我解析错了」
    func testMetricsLineExplainsEmptyResponse() {
        let diag: [String: Any] = [
            "metrics": [
                "html_len": 1_201_940,
                "tables": 0,
                "iframes": ["/student/teachingResources/freeClassroom/todayList"],
                "section_hits": 0,
                "room_hits": 0,
            ],
        ]
        let line = FreeClassroomRepository.metricsLine(diag)
        XCTAssertTrue(line.contains("1.1 MB"), line)
        XCTAssertTrue(line.contains("表格 0 个"), line)
        XCTAssertTrue(line.contains("iframe 1 个"), line)
        XCTAssertTrue(line.contains("「第N节」0 处"), line)
        XCTAssertEqual(FreeClassroomRepository.metricsLine(nil), "")
        XCTAssertEqual(FreeClassroomRepository.metricsLine(["tried": []]), "")
    }

    func testCustomPaginationPreservesServerTotal() throws {
        // 合成桥接响应：只有一页记录时也必须保留服务端总数，不能当作全部结果。
        let raw = """
        {"ok":true,"page":2,"page_size":10,"total_count":496,
         "sections":[{"period":5,"label":"第5节","time":"",
                      "rooms":[{"room":"合成教学楼 · 合成教室","capacity":30}]}]}
        """
        let page = try FreeClassroomRepository.parse(raw)
        XCTAssertEqual(page.pageNumber, 2)
        XCTAssertEqual(page.pageSize, 10)
        XCTAssertEqual(page.totalCount, 496)
        XCTAssertEqual(page.totalRooms, 1)
    }

    func testSelectedPeriodsRequireEveryPeriodAndDoNotInferMissingOnes() {
        // 合成聚合记录，仅验证多选交集，不代表真实教室空闲。
        let rows = [FreeClassroom.RoomRow(room: "合成甲", capacity: 0, periods: [1, 2, 3, 7]),
                    FreeClassroom.RoomRow(room: "合成乙", capacity: 0, periods: [1, 2]),
                    FreeClassroom.RoomRow(room: "合成丙", capacity: 0, periods: [9, 10])]
        XCTAssertEqual(FreeClassroom.matchingRows(rows, periods: [1, 3]).map(\.room), ["合成甲"])
        // 选第一、三节只筛教室，不能丢掉这间教室第二、七节的空闲蓝格。
        XCTAssertEqual(FreeClassroom.matchingRows(rows, periods: [1, 3]).first?.periods, [1, 2, 3, 7])
        XCTAssertEqual(FreeClassroom.matchingRows(rows, periods: []).count, 3)
        XCTAssertTrue(FreeClassroom.matchingRows(rows, periods: [4]).isEmpty)
        XCTAssertEqual(FreeClassroom.periodLabels.count, 10)
        XCTAssertEqual(FreeClassroom.periodLabels.first, "第一节")
        XCTAssertEqual(FreeClassroom.periodLabels.last, "第十节")
    }

    func testUnconfirmedRecordsUseSportsCategoryWithoutChangingRawSnapshot() {
        // 合成归属记录，仅验证用户分类，不代表实际体育场或真实空闲状态。
        let raw = FreeClassroom.Page(sections: [
            .init(period: 1, label: "合成节次", time: "", rooms: [
                .init(room: "合成待确认教室", capacity: 30, buildingName: "教室归属待确认", campus: "02"),
                .init(room: "合成待确认场地", capacity: 0, buildingName: "场地归属待确认", campus: "01"),
                .init(room: "合成已确认", capacity: 30, building: "02|03", buildingName: "合成教学楼", campus: "02")]),
            .init(period: 7, label: "合成节次", time: "", rooms: [
                .init(room: "合成待确认教室", capacity: 30, buildingName: "教室归属待确认", campus: "02")])])
        let displayed = raw.groupingUnconfirmedRooms()
        XCTAssertEqual(displayed.sections.map(\.period), [1, 7])
        XCTAssertEqual(displayed.sections.map { $0.rooms.count }, [3, 1])
        XCTAssertEqual(displayed.roomRows.first { $0.room == "合成待确认教室" }?.buildingName, "体育场")
        XCTAssertEqual(displayed.buildingOptions.filter { $0.name == "体育场" }.map(\.campus), ["01", "02"])
        XCTAssertEqual(displayed.buildingOptions.last?.value, "02|~sports")
        XCTAssertEqual(FreeClassroom.selectedBuilding(in: displayed.buildingOptions, campus: "02", current: ""), "02|03")
        XCTAssertEqual(raw.sections[0].rooms[0].building, "")
        XCTAssertEqual(raw.sections[0].rooms[0].buildingName, "教室归属待确认")
    }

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
