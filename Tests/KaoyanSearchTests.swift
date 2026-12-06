import XCTest
@testable import SchedR

/// 择校查询：关键词命中与排序规则。
final class KaoyanSearchTests: XCTestCase {

    private func school(
        _ name: String, region: String = "北京",
        doubleFirst: Bool = false, selfMarking: Bool = false, graduate: Bool = false
    ) -> KaoyanSchool {
        KaoyanSchool(
            name: name, region: region, department: "教育部",
            doubleFirstClass: doubleFirst, selfMarking: selfMarking,
            hasGraduateSchool: graduate
        )
    }

    private func offering(
        school: String, college: String = "计算机学院", code: String = "081200",
        major: String = "计算机科学与技术", enrollment: String = "50",
        region: String = "北京"
    ) -> KaoyanOffering {
        KaoyanOffering(
            school: school, college: college, majorCode: code, majorName: major,
            degreeType: "学术学位", region: region, enrollment: enrollment, planned: ""
        )
    }

    private func catalog() -> KaoyanCatalog {
        KaoyanCatalog(
            schools: [
                school("清华大学", doubleFirst: true, selfMarking: true, graduate: true),
                school("北京科技大学", graduate: true),
                school("天津工业大学", region: "天津"),
            ],
            offerings: [
                offering(school: "清华大学", enrollment: "20"),
                offering(school: "北京科技大学", enrollment: "80"),
                offering(school: "天津工业大学", code: "085400", major: "电子信息",
                         enrollment: "120", region: "天津"),
            ]
        )
    }

    // MARK: - 关键词

    func testSearchBySchoolName() {
        let results = catalog().search("清华")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.school, "清华大学")
    }

    func testSearchByMajorCode() {
        let results = catalog().search("0854")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.majorName, "电子信息")
    }

    func testSearchByRegion() {
        let results = catalog().search("天津")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.school, "天津工业大学")
    }

    func testEmptyKeywordReturnsAll() {
        XCTAssertEqual(catalog().search("").count, 3)
        XCTAssertEqual(catalog().search("   ").count, 3, "空白关键词等同于不筛选")
    }

    func testOnlyDoubleFirstFilter() {
        let results = catalog().search("", onlyDoubleFirst: true)
        XCTAssertEqual(results.map(\.school), ["清华大学"])
    }

    // MARK: - 排序

    func testSortChainMatchesUpstream() {
        let results = catalog().search("")
        // 排序链条（与 Kotlin 一致）：
        //   自划线 ↓ > 双一流 ↓ > 有研究生院 ↓ > 招生人数 ↓ > 校名 ↑
        // 清华：自划线 → 第一
        // 北科大：有研究生院、招生 80 → 第二
        // 天工大：无研究生院、招生 120 → 第三（招生多但研究生院优先级更高）
        XCTAssertEqual(results.map(\.school), ["清华大学", "北京科技大学", "天津工业大学"])
    }

    // MARK: - 院校维度

    func testSearchSchools() {
        // 只命中一个
        XCTAssertEqual(catalog().searchSchools("科技").map(\.name), ["北京科技大学"])

        // 校名或地区命中，仍按自划线优先排序
        let beijing = catalog().searchSchools("北京")
        XCTAssertEqual(beijing.count, 2)
        XCTAssertEqual(beijing.first?.name, "清华大学", "清华地区是北京，且自划线优先")

        XCTAssertEqual(catalog().searchSchools("").count, 3)
        XCTAssertEqual(catalog().searchSchools("", onlyDoubleFirst: true).map(\.name), ["清华大学"])
    }

    func testSchoolInfoLookup() {
        XCTAssertEqual(catalog().schoolInfo("清华大学")?.selfMarking, true)
        XCTAssertNil(catalog().schoolInfo("不存在的学校"))
    }

    // MARK: - 解析

    func testParseSchoolsFromCompressedKeys() {
        let json = """
        [{"n":"北京大学","r":"北京","d":"教育部","f":1,"z":1,"g":1},
         {"n":"","r":"北京"},
         {"n":"某学院","r":"天津","d":"天津市","f":0,"z":0,"g":1}]
        """
        let schools = KaoyanRepository.parseSchools(Data(json.utf8))
        XCTAssertEqual(schools.count, 2, "空校名应被丢弃")
        XCTAssertEqual(schools[0].name, "北京大学")
        XCTAssertTrue(schools[0].doubleFirstClass)
        XCTAssertTrue(schools[0].selfMarking)
        XCTAssertFalse(schools[1].doubleFirstClass)
        XCTAssertTrue(schools[1].hasGraduateSchool)
    }

    func testParseOfferings() {
        let json = """
        [{"s":"北京大学","c":"信息科学技术学院","mc":"081200","m":"计算机科学与技术",
          "d":"学术学位","r":"北京","e":56,"p":"专业：56(不含推免)"},
         {"s":""}]
        """
        let offerings = KaoyanRepository.parseOfferings(Data(json.utf8))
        XCTAssertEqual(offerings.count, 1)
        XCTAssertEqual(offerings[0].enrollment, "56", "数字字段也应转成字符串")
        XCTAssertEqual(offerings[0].enrollmentCount, 56)
    }

    // MARK: - 边界

    /// 关键词首尾空白要裁掉：用户从别处粘过来常带空格
    func testKeywordIsTrimmed() {
        XCTAssertEqual(catalog().search("  清华  ").count, 1)
        XCTAssertEqual(catalog().search("\n清华\t").count, 1)
    }

    /// 只命中学院名也要能搜到（现有实现查了 college，但之前没有测试守着）
    func testSearchByCollege() {
        var c = catalog()
        c = KaoyanCatalog(
            schools: c.schools,
            offerings: [
                offering(school: "清华大学", college: "自动化系"),
                offering(school: "北京科技大学", college: "计算机学院"),
            ]
        )
        let results = c.search("自动化")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.college, "自动化系")
    }

    /// 专业代码是前缀匹配：输入前四位应命中六位代码
    func testMajorCodePrefixMatch() {
        let results = catalog().search("0854")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.majorCode, "085400")
    }

    /// 搜不到时返回空数组，不是全部
    func testNoMatchReturnsEmpty() {
        XCTAssertTrue(catalog().search("不存在的学校名").isEmpty)
    }

    /// 只有空白的关键词等同空关键词 → 返回全部（而不是空）
    func testWhitespaceOnlyKeywordReturnsAll() {
        XCTAssertEqual(catalog().search("   ").count, catalog().search("").count)
    }

    /// 关键词 + 双一流筛选要同时生效
    func testKeywordAndDoubleFirstFilterCombine() {
        let all = catalog().search("大学")
        let filtered = catalog().search("大学", onlyDoubleFirst: true)
        XCTAssertGreaterThan(all.count, filtered.count)
        XCTAssertTrue(filtered.allSatisfy { $0.school == "清华大学" })
    }
}
