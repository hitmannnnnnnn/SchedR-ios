import XCTest
@testable import SchedR

/// 课程类型画像：聚合、学分估算、类型推断、含金量。
final class CourseTypePortraitTests: XCTestCase {

    private func course(
        _ name: String, day: Int = 1, start: Int = 1, end: Int = 2,
        weeks: [Int] = Array(1...8)
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "", teacher: "", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: weeks, weeksText: ""
        )
    }

    func testLessonsPerWeek() {
        XCTAssertEqual(CourseTypePortraitCalculator.lessons(course("A", start: 1, end: 2)), 2)
        XCTAssertEqual(CourseTypePortraitCalculator.lessons(course("A", start: 3, end: 3)), 1)
        XCTAssertEqual(CourseTypePortraitCalculator.lessons(course("A", start: 5, end: 6)), 2)
    }

    func testCreditsFallBackToLessonsPerWeek() {
        // 没填 meta 学分时，按「每周节数」估：2 节 → 2 学分
        let portrait = CourseTypePortraitCalculator.compute(courses: [course("高等数学")])
        XCTAssertEqual(portrait.totalCredits, 2, accuracy: 0.0001)
        XCTAssertEqual(portrait.totalLessons, 2 * 8, "2 节/周 × 8 周")
        XCTAssertEqual(portrait.creditsGold, 8, accuracy: 0.0001, "16 节 / 2 学分")
    }

    func testMetaCreditsOverride() {
        let portrait = CourseTypePortraitCalculator.compute(
            courses: [course("高等数学")],
            overrides: ["高等数学": CourseMeta(type: CourseType.major, credits: 4)]
        )
        XCTAssertEqual(portrait.totalCredits, 4, accuracy: 0.0001, "手填学分优先")
        XCTAssertEqual(portrait.creditsGold, 4, accuracy: 0.0001)
    }

    func testTypeInference() {
        let portrait = CourseTypePortraitCalculator.compute(courses: [
            course("高等数学"),
            course("大学英语", day: 2),
            course("物理实验", day: 3),
            course("艺术鉴赏", day: 4),
        ])
        XCTAssertEqual(Set(portrait.items.map(\.type)),
                       [CourseType.major, CourseType.pub, CourseType.exp, CourseType.ele])
    }

    func testMetaTypeOverridesInference() {
        let portrait = CourseTypePortraitCalculator.compute(
            courses: [course("高等数学")],
            overrides: ["高等数学": CourseMeta(type: CourseType.ele, credits: 2)]
        )
        XCTAssertEqual(portrait.items.first?.type, CourseType.ele)
    }

    func testSameCourseMultipleBlocksMerged() {
        // 教务把同一门课拆成两条（不同节次）
        let portrait = CourseTypePortraitCalculator.compute(courses: [
            course("高等数学", start: 1, end: 2),
            course("高等数学", start: 3, end: 4),
        ])
        XCTAssertEqual(portrait.items.count, 1, "同一门课应聚合成一条")
        XCTAssertEqual(portrait.totalLessons, 4 * 8, "4 节/周 × 8 周")
        XCTAssertEqual(portrait.totalCredits, 4, accuracy: 0.0001, "每周 4 节 → 4 学分")
    }

    func testMajorVersusSoftLessons() {
        let portrait = CourseTypePortraitCalculator.compute(courses: [
            course("高等数学", start: 1, end: 2),
            course("体育", day: 2, start: 3, end: 4),
        ])
        XCTAssertEqual(portrait.majorLessons, 16, "高数 2 节/周 × 8 周")
        XCTAssertEqual(portrait.softLessons, 16, "体育属于公共课，计入水课")
    }

    func testSortedByLessonsDescending() {
        let portrait = CourseTypePortraitCalculator.compute(courses: [
            course("体育", day: 2, start: 1, end: 2, weeks: [1, 2]),
            course("高等数学", start: 3, end: 6, weeks: Array(1...16)),
        ])
        XCTAssertEqual(portrait.items.first?.type, CourseType.major, "课时多的排前面")
    }

    func testEmptyInput() {
        let portrait = CourseTypePortraitCalculator.compute(courses: [])
        XCTAssertTrue(portrait.isEmpty)
        XCTAssertEqual(portrait.creditsGold, 0)
    }
}
