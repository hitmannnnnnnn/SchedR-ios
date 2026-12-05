import XCTest
@testable import SchedR

/// Widget 快照组装：给定课表和某一天，算出那天按时间排好的课。
final class WidgetSnapshotTests: XCTestCase {

    private let calendar = Calendar.current

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      _ hour: Int = 8, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private func settings() -> AppSettings {
        var settings = AppSettings()
        settings.termStartEpochDay = EpochDay.day(from: date(2026, 9, 7, 0, 0))
        settings.termStartXnm = 2026
        settings.termStartTerm = 1
        settings.termWeeks = 16
        return settings
    }

    private func course(_ name: String, day: Int, start: Int, end: Int,
                        place: String = "明理楼101") -> CourseBlock {
        CourseBlock(
            name: name, place: place, teacher: "", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: Array(1...16), weeksText: ""
        )
    }

    // MARK: - 测试

    func testOnlyTodaysCoursesIncluded() {
        let schedule = CachedSchedule(
            xnm: 2026, term: 1,
            student: StudentInfo(name: "张三"),
            courses: [
                course("周一课", day: 1, start: 1, end: 2),
                course("周三课", day: 3, start: 3, end: 4),
            ]
        )
        // 2026-09-21 是周一
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: schedule, settings: settings(),
            now: date(2026, 9, 21, 7, 0), calendar: calendar
        )

        // 先把前提锁死：学期起始日算错会让后面所有断言失去意义
        XCTAssertEqual(settings().termStartEpochDay, 20703, "2026-09-07 的 epochDay")
        XCTAssertEqual(snapshot.courses.map(\.name), ["周一课"])
        XCTAssertEqual(snapshot.studentName, "张三")
        XCTAssertEqual(snapshot.week, 3)
        XCTAssertEqual(snapshot.courses.first?.timeText, "08:00", "第 1 节 08:00")
        XCTAssertEqual(snapshot.courses.first?.periodText, "1-2节")
    }

    func testCoursesSortedByStartPeriod() {
        let schedule = CachedSchedule(
            xnm: 2026, term: 1,
            courses: [
                course("下午课", day: 1, start: 6, end: 7),
                course("上午课", day: 1, start: 1, end: 2),
            ]
        )
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: schedule, settings: settings(),
            now: date(2026, 9, 21, 6, 0), calendar: calendar
        )
        XCTAssertEqual(snapshot.courses.map(\.name), ["上午课", "下午课"])
    }

    func testEmptyScheduleProducesEmptySnapshot() {
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: nil, settings: settings(), now: date(2026, 9, 21), calendar: calendar
        )
        XCTAssertTrue(snapshot.isEmpty)
        XCTAssertEqual(snapshot.week, 0)
    }

    func testWeekendDayMapsToSunday() {
        XCTAssertEqual(
            WidgetSnapshotBuilder.isoWeekday(date(2026, 9, 21), calendar: calendar), 1
        )
        XCTAssertEqual(
            WidgetSnapshotBuilder.isoWeekday(date(2026, 9, 27), calendar: calendar), 7
        )
    }

    func testSnapshotRoundTripThroughStore() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let schedule = CachedSchedule(
            xnm: 2026, term: 1,
            courses: [course("周一课", day: 1, start: 1, end: 2)]
        )
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: schedule, settings: settings(),
            now: date(2026, 9, 21, 7, 0), calendar: calendar
        )
        XCTAssertTrue(WidgetSnapshotStore.save(snapshot, directory: directory))

        let loaded = WidgetSnapshotStore.load(directory: directory)
        XCTAssertEqual(loaded, snapshot)
        XCTAssertEqual(loaded.courses.count, 1)
    }
}
