import XCTest
@testable import SchedR

/// 好友课表：节次解析、课程解析、存储、好友码。
final class FriendTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-friend-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 节次解析

    func testParseSection() {
        XCTAssertEqual(FriendFetcher.parseSection("1-2").0, 1)
        XCTAssertEqual(FriendFetcher.parseSection("1-2").1, 2)
        XCTAssertEqual(FriendFetcher.parseSection("3").0, 3)
        XCTAssertEqual(FriendFetcher.parseSection("3").1, 3)
        XCTAssertEqual(FriendFetcher.parseSection("10-13").0, 10)
        XCTAssertEqual(FriendFetcher.parseSection("10-13").1, 13)
        XCTAssertEqual(FriendFetcher.parseSection("1—2").0, 1, "破折号也要能分")
        XCTAssertEqual(FriendFetcher.parseSection("1~2").1, 2)
        XCTAssertEqual(FriendFetcher.parseSection("").0, 1, "空串兜底为第 1 节")
        XCTAssertEqual(FriendFetcher.parseSection("abc").0, 1)
    }

    func testParseSectionDoesNotNormalizeOrder() {
        // ★ 与 ScheduleRepository.parseSection 的行为差异：这里不归一化，原样取
        XCTAssertEqual(FriendFetcher.parseSection("4-2").0, 4)
        XCTAssertEqual(FriendFetcher.parseSection("4-2").1, 2)

        XCTAssertEqual(ScheduleRepository.parseSection("4-2").0, 2,
                       "我的课表那条路径会把顺序摆正")
    }

    // MARK: - 课程解析

    func testParseCourses() {
        // 合成数据：字段名取自上游 FriendFetcher 的解析代码
        let root: [String: Any] = [
            "year": 2026,
            "term": 1,
            "username": "张三",
            "class_name": "计算机2101",
            "courses": [
                ["course": "高等数学", "place": "明理楼", "teacher": "李四", "campus": "",
                 "week_day": 1, "section": "1", "weeks_arr": [1, 2, 3], "weeks_text": "1-3周"],
                ["course": "高等数学", "place": "明理楼", "teacher": "李四", "campus": "",
                 "week_day": 1, "section": "2", "weeks_arr": [1, 2, 3], "weeks_text": "1-3周"],
                ["course": "", "week_day": 1, "section": "1", "weeks_arr": [1]],
                ["course": "坏数据", "week_day": 9, "section": "1", "weeks_arr": [1]],
                ["course": "没周次", "week_day": 2, "section": "1", "weeks_arr": []],
            ],
        ]
        let courses = FriendFetcher.parseCourses(root)

        XCTAssertEqual(courses.count, 1, "空课名、非法星期、空周次都应被丢弃")
        XCTAssertEqual(courses[0].name, "高等数学")
        XCTAssertEqual(courses[0].startPeriod, 1, "1-2 节合并成一整块")
        XCTAssertEqual(courses[0].endPeriod, 2)
    }

    func testParseSections() {
        let root: [String: Any] = [
            "sections": [
                ["period": 2, "start": "08:45", "end": "09:25"],
                ["period": 1, "start": "08:00", "end": "08:40"],
                ["period": 3, "start": "坏", "end": "10:15"],
            ],
        ]
        let periods = FriendFetcher.parseSections(root)
        XCTAssertEqual(periods.count, 2, "格式不对的节次应被丢弃")
        XCTAssertEqual(periods.map(\.period), [1, 2], "应按节次排序")
        XCTAssertEqual(periods[0].startText, "08:00")
        XCTAssertEqual(periods[1].endText, "09:25")
    }

    // MARK: - 验证码与错误映射

    func testNeedsCaptchaMessageIsActionable() {
        // 这句文案是用户唯一能看到的提示，必须告诉他「去输验证码」而不是「做不到」
        let message = FriendFetcher.FetchError.needsCaptcha.errorDescription ?? ""
        XCTAssertTrue(message.contains("验证码"), "实际：\(message)")
        XCTAssertFalse(message.contains("暂时抓不了"), "不该再出现「做不到」的说法")
    }

    func testErrorMessagesAreNonEmpty() {
        let errors: [FriendFetcher.FetchError] = [
            .needsCaptcha, .badCredentials, .emptySchedule, .failed(""), .failed("原始错误"),
        ]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error) 缺少文案")
        }
    }

    // MARK: - 存储

    func testStoreRoundTrip() {
        let store = FriendsStore(directory: directory)
        var friend = Friend(id: "f1", nickname: "小王", account: "2021002")
        friend.xnm = 2026
        friend.courses = [
            CourseBlock(
                name: "课", place: "", teacher: "", campus: "",
                dayOfWeek: 1, startPeriod: 1, endPeriod: 2, weeks: [1], weeksText: ""
            )
        ]

        store.save([friend])
        let loaded = store.list()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.nickname, "小王")
        XCTAssertEqual(loaded.first?.courses.count, 1)
        XCTAssertEqual(loaded.first?.hasSchedule, true)
    }

    func testUpsertReplacesExisting() {
        let store = FriendsStore(directory: directory)
        store.upsert(Friend(id: "f1", nickname: "小王"))
        store.upsert(Friend(id: "f1", nickname: "老王"))
        XCTAssertEqual(store.list().count, 1, "同 id 应替换而不是追加")
        XCTAssertEqual(store.list().first?.nickname, "老王")
    }

    func testRemoveAndRename() {
        let store = FriendsStore(directory: directory)
        store.upsert(Friend(id: "f1", nickname: "小王"))
        store.upsert(Friend(id: "f2", nickname: "小李"))

        store.rename(id: "f1", nickname: "大王")
        XCTAssertEqual(store.list().first { $0.id == "f1" }?.nickname, "大王")

        store.remove(id: "f1")
        XCTAssertEqual(store.list().count, 1)
        XCTAssertEqual(store.list().first?.id, "f2")
    }

    // MARK: - 好友码

    func testMyCodeIsStable() {
        let store = FriendsStore(directory: directory)
        let first = store.myCode()
        let second = store.myCode()
        XCTAssertEqual(first, second, "同一个仓库生成后应固定下来")
        XCTAssertEqual(first.count, FriendsStore.codeLength)
    }

    func testMakeCodeUsesSafeAlphabet() {
        for _ in 0..<50 {
            let code = FriendsStore.makeCode()
            XCTAssertEqual(code.count, 6)
            for character in code {
                XCTAssertTrue(
                    FriendsStore.alphabet.contains(character),
                    "字符 \(character) 不在安全字符集里"
                )
            }
            // 这几个字符容易看错，必须排除
            for banned in ["0", "O", "1", "I", "L"] {
                XCTAssertFalse(code.contains(banned), "不应出现易混字符 \(banned)")
            }
        }
    }

    // MARK: - 模型

    func testFriendCodableRoundTrip() throws {
        var friend = Friend(id: "f1", code: "7K2M9P", nickname: "小王")
        friend.student = StudentInfo(name: "王五", studentId: "2021002")
        friend.periodTimes = [
            PeriodTime(period: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 40)
        ]

        let data = try JSONEncoder().encode(friend)
        let decoded = try JSONDecoder().decode(Friend.self, from: data)
        XCTAssertEqual(decoded, friend)
    }

    func testFriendDecodesWithMissingOptionalFields() throws {
        let json = #"{"id":"f1"}"#
        let friend = try JSONDecoder().decode(Friend.self, from: Data(json.utf8))
        XCTAssertEqual(friend.id, "f1")
        XCTAssertEqual(friend.term, 1, "缺字段时按上游默认值")
        XCTAssertFalse(friend.hasSchedule)
        XCTAssertEqual(friend.toSchedule().courses.count, 0)
    }

    func testToScheduleMapsFields() {
        var friend = Friend(id: "f1")
        friend.xnm = 2026
        friend.term = 2
        friend.cachedAt = 1_700_000_000_000
        friend.student = StudentInfo(name: "李四")

        let schedule = friend.toSchedule()
        XCTAssertEqual(schedule.xnm, 2026)
        XCTAssertEqual(schedule.term, 2)
        XCTAssertEqual(schedule.fetchedAt, 1_700_000_000_000)
        XCTAssertEqual(schedule.student.name, "李四")
    }
}
