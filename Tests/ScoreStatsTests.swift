import XCTest
@testable import SchedR

/// 成绩统计与解析。对应 Kotlin `ui/study/ScoreStats.kt` 的取舍规则。
final class ScoreStatsTests: XCTestCase {

    private func item(
        _ course: String, _ score: String, credit: String = "", gpa: String = ""
    ) -> ScoreItem {
        ScoreItem(course: course, score: score, credit: credit, gpa: gpa)
    }

    // MARK: - 统计

    func testWeightedAverageAndGpa() {
        let items = [
            item("高数", "90", credit: "4", gpa: "4.0"),
            item("大英", "80", credit: "2", gpa: "3.0"),
            item("物理", "70"),  // 没学分 → 不进加权
        ]
        let stats = scoreStatsOf(items)

        XCTAssertEqual(stats.count, 3)
        XCTAssertEqual(stats.totalCredit, 6, accuracy: 0.0001)
        XCTAssertEqual(stats.weightedAverage, (90.0 * 4 + 80.0 * 2) / 6, accuracy: 0.0001)
        XCTAssertEqual(stats.average, 80, accuracy: 0.0001)
        XCTAssertEqual(stats.weightedGpa ?? -1, (4.0 * 4 + 3.0 * 2) / 6, accuracy: 0.0001)
        XCTAssertEqual(stats.passCount, 3)
        XCTAssertEqual(stats.failCount, 0)
    }

    func testNonNumericScoresAreExcludedEntirely() {
        let items = [
            item("高数", "90", credit: "4"),
            item("体育", "优秀", credit: "1"),
            item("实习", "合格", credit: "2"),
        ]
        let stats = scoreStatsOf(items)

        XCTAssertEqual(stats.count, 1, "只有数字成绩参与统计")
        XCTAssertEqual(stats.unknownCount, 2)
        XCTAssertEqual(stats.totalCredit, 4, "等级制的学分也不计入")
        XCTAssertEqual(stats.weightedAverage, 90, accuracy: 0.0001)
        XCTAssertEqual(stats.passRate, 100, accuracy: 0.0001, "等级制不进及格率分母")
    }

    func testFailCountAndPassRate() {
        let items = [
            item("高数", "55", credit: "3"),
            item("大英", "60", credit: "2"),
            item("物理", "88", credit: "3"),
        ]
        let stats = scoreStatsOf(items)
        XCTAssertEqual(stats.failCount, 1)
        XCTAssertEqual(stats.passCount, 2)
        XCTAssertEqual(stats.passRate, 200.0 / 3.0, accuracy: 0.0001)
    }

    func testNoGpaYieldsNil() {
        let stats = scoreStatsOf([item("高数", "90", credit: "4")])
        XCTAssertNil(stats.weightedGpa, "完全没有绩点数据时必须是 nil，不能是 0")
    }

    func testEmptyInput() {
        let stats = scoreStatsOf([])
        XCTAssertFalse(stats.hasAny)
        XCTAssertEqual(stats.passRate, 0)
        XCTAssertNil(stats.weightedGpa)
    }

    // MARK: - 档位

    func testScoreLevelBoundaries() {
        XCTAssertEqual(scoreLevelOf("100"), .excellent)
        XCTAssertEqual(scoreLevelOf("90"), .excellent)
        XCTAssertEqual(scoreLevelOf("89.9"), .good)
        XCTAssertEqual(scoreLevelOf("80"), .good)
        XCTAssertEqual(scoreLevelOf("70"), .middle)
        XCTAssertEqual(scoreLevelOf("60"), .pass)
        XCTAssertEqual(scoreLevelOf("59.9"), .fail)
        XCTAssertEqual(scoreLevelOf("优秀"), .unknown)
        XCTAssertEqual(scoreLevelOf(""), .unknown)
    }

    // MARK: - 解析

    func testParseScoresJSON() {
        let raw = """
        {
          "items": [
            {"course":"高等数学","score":"92","credit":"4","gpa":"4.0",
             "nature":"必修","teacher":"李四","term":"2025-2026-1","code":"MATH101"},
            {"course":"","score":"80"},
            {"score":"70"}
          ],
          "note":"共 1 条",
          "fetched_at": 1767225600000
        }
        """
        let page = ScoreRepository.parseScores(raw)

        XCTAssertEqual(page.items.count, 1, "空课名的条目应被丢弃")
        XCTAssertEqual(page.items[0].course, "高等数学")
        XCTAssertEqual(page.items[0].code, "MATH101")
        XCTAssertEqual(page.note, "共 1 条")
        XCTAssertEqual(page.fetchedAt, 1767225600000)
        XCTAssertFalse(page.needsLogin)
    }

    func testParseScoresMissingFields() {
        let page = ScoreRepository.parseScores("""
        {"items":[{"course":"体育"}]}
        """)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].score, "")
        XCTAssertEqual(page.items[0].credit, "")
        XCTAssertEqual(page.fetchedAt, 0)
    }

    func testParseScoresInvalidJSON() {
        let page = ScoreRepository.parseScores("not json")
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertFalse(page.note.isEmpty, "解析失败要给出说明，不能静默空表")
    }

    // MARK: - 考试解析

    func testParseExamsJSON() {
        let raw = """
        {
          "items": [
            {"course":"高等数学","time_text":"2026-01-12 09:00-11:00","place":"明理楼101",
             "seat":"32","name":"期末考试","teacher":"李四","start_at":1768179600000},
            {"course":""},
            {"time_text":"坏数据"}
          ],
          "note":"共 1 场",
          "fetched_at": 1767225600000
        }
        """
        let page = ScoreRepository.parseExams(raw)

        XCTAssertEqual(page.items.count, 1, "空课名的条目应被丢弃")
        XCTAssertEqual(page.items[0].course, "高等数学")
        XCTAssertEqual(page.items[0].place, "明理楼101")
        XCTAssertEqual(page.items[0].seat, "32")
        XCTAssertEqual(page.items[0].startAt, 1768179600000)
        XCTAssertEqual(page.note, "共 1 场")
    }

    func testParseExamsMissingStartTime() {
        let page = ScoreRepository.parseExams("""
        {"items":[{"course":"大学英语","time_text":"待定"}]}
        """)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].startAt, 0, "没有结构化时间时应为 0，界面据此隐藏倒计时")
    }

    // MARK: - 解析边界（真实抓取里会遇到的脏数据）

    /// 字段首尾带空白：教务页面抓下来常有 `\n` 和空格
    func testTrimWhitespaceInFields() throws {
        let page = ScoreRepository.parseScores("""
        {"items":[{"course":"  高等数学\\n","score":" 92 ","teacher":" 李四 "}]}
        """)
        XCTAssertEqual(page.items.count, 1, "说明：\(page.note)")
        let item = try XCTUnwrap(page.items.first)
        XCTAssertEqual(item.course, "高等数学")
        XCTAssertEqual(item.score, "92")
        XCTAssertEqual(item.teacher, "李四")
    }

    /// 数字字段可能是 JSON 数字而不是字符串 —— 不能因此丢数据
    func testNumericValuesAreAccepted() {
        let page = ScoreRepository.parseScores("""
        {"items":[{"course":"体育","score":88,"credit":1,"start_at":0}]}
        """)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].score, "88")
        XCTAssertEqual(page.items[0].credit, "1")
    }

    /// 课名全是空白 → 等同于空课名，应被丢弃
    func testWhitespaceOnlyCourseIsDropped() {
        let page = ScoreRepository.parseScores("""
        {"items":[{"course":"   ","score":"90"},{"course":"\\t\\n"}]}
        """)
        XCTAssertTrue(page.items.isEmpty)
    }

    /// items 不是数组（服务端改了结构）→ 空列表 + 说明，而不是崩
    func testItemsNotArrayYieldsEmpty() {
        let page = ScoreRepository.parseScores("""
        {"items":{"course":"高等数学"},"note":"结构异常"}
        """)
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(page.note, "结构异常")
    }

    /// 顶层是数组而不是对象 → 解析失败要说明
    func testRootArrayIsRejected() {
        let page = ScoreRepository.parseScores("[{\"course\":\"高等数学\"}]")
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertFalse(page.note.isEmpty)
    }

    /// fetched_at 是字符串数字（有的接口这么给）
    func testFetchedAtAsString() {
        let page = ScoreRepository.parseScores("""
        {"items":[],"fetched_at":"1767225600000"}
        """)
        XCTAssertEqual(page.fetchedAt, 1767225600000)
    }

    /// 全角数字保持原样，交给统计层判为非数值（不能在这里瞎转）
    func testFullWidthDigitsAreKeptAsIs() {
        let page = ScoreRepository.parseScores("""
        {"items":[{"course":"体育","score":"８５"}]}
        """)
        XCTAssertEqual(page.items[0].score, "８５")
        XCTAssertEqual(scoreLevelOf(page.items[0].score), .unknown,
                       "全角数字不是可解析的数值，档位应为 unknown")
    }

    /// 考试项缺 start_at 时不能变成 1970 年
    func testExamWithoutStartAt() {
        let page = ScoreRepository.parseExams("""
        {"items":[{"course":"高等数学","time_text":"待定"}]}
        """)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].startAt, 0)
        XCTAssertEqual(page.items[0].timeText, "待定")
    }

    /// 考试时间给了非法值：保留原文本，startAt 归零
    func testExamWithGarbageStartAt() {
        let page = ScoreRepository.parseExams("""
        {"items":[{"course":"高等数学","start_at":"不是时间"}]}
        """)
        XCTAssertEqual(page.items[0].startAt, 0)
    }

    /// 同分不同课不能被去重（教务确实会有同名课不同教学班）
    func testDuplicateCoursesAreKept() {
        let page = ScoreRepository.parseScores("""
        {"items":[
          {"course":"体育","score":"90","code":"PE01"},
          {"course":"体育","score":"85","code":"PE02"}
        ]}
        """)
        XCTAssertEqual(page.items.count, 2, "同名不同代码的课都是有效记录")
    }
}
