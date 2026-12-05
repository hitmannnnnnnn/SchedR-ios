import Foundation

// MARK: - 与 Kotlin `data/model/Models.kt` 一一对应
//
// ★ 字段名必须与 kotlinx.serialization 的输出完全一致。
//   这些 JSON 同时是 App 的本地缓存格式，改名字会导致老缓存读不出来。
// ★ Kotlin 的默认值参数（构造函数默认值）在 Swift 里不会自动生效，
//   所以每个带默认值的结构体都手写 `init(from:)`，用 decodeIfPresent 兜底。

/// 一门课程在课表中的一个「格子」：第 dayOfWeek 天的第 startPeriod..endPeriod 节，
/// 在 weeks 中的每一周上课。字段名与 new-school-sdk 解析结果保持一致。
struct CourseBlock: Codable, Hashable, Identifiable {
    var name: String
    var place: String
    var teacher: String
    var campus: String
    var dayOfWeek: Int
    var startPeriod: Int
    var endPeriod: Int
    var weeks: [Int]
    var weeksText: String
    var className: String
    /// 一次性调课 / 补课标记（梧州金智：单周值 = 一次性）。
    /// 不参与 stableKey，加它不会让已有的隐藏 / 调课规则失效。
    var isOneOff: Bool

    var id: String { stableKey }

    /// 本地管理（隐藏 / 恢复 / 调课）用的稳定标识：同一门课的同一格子。
    var stableKey: String {
        [name, String(dayOfWeek), String(startPeriod), String(endPeriod), teacher, className]
            .joined(separator: "|")
    }

    func coversWeek(_ week: Int) -> Bool { weeks.contains(week) }

    init(
        name: String, place: String, teacher: String, campus: String,
        dayOfWeek: Int, startPeriod: Int, endPeriod: Int,
        weeks: [Int], weeksText: String,
        className: String = "", isOneOff: Bool = false
    ) {
        self.name = name
        self.place = place
        self.teacher = teacher
        self.campus = campus
        self.dayOfWeek = dayOfWeek
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.weeks = weeks
        self.weeksText = weeksText
        self.className = className
        self.isOneOff = isOneOff
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        place = try c.decode(String.self, forKey: .place)
        teacher = try c.decode(String.self, forKey: .teacher)
        campus = try c.decode(String.self, forKey: .campus)
        dayOfWeek = try c.decode(Int.self, forKey: .dayOfWeek)
        startPeriod = try c.decode(Int.self, forKey: .startPeriod)
        endPeriod = try c.decode(Int.self, forKey: .endPeriod)
        weeks = try c.decode([Int].self, forKey: .weeks)
        weeksText = try c.decode(String.self, forKey: .weeksText)
        className = try c.decodeIfPresent(String.self, forKey: .className) ?? ""
        isOneOff = try c.decodeIfPresent(Bool.self, forKey: .isOneOff) ?? false
    }
}

struct StudentInfo: Codable, Hashable {
    var name: String
    var studentId: String
    var className: String
    var department: String
    var major: String
    var grade: String

    init(
        name: String = "", studentId: String = "", className: String = "",
        department: String = "", major: String = "", grade: String = ""
    ) {
        self.name = name
        self.studentId = studentId
        self.className = className
        self.department = department
        self.major = major
        self.grade = grade
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        studentId = try c.decodeIfPresent(String.self, forKey: .studentId) ?? ""
        className = try c.decodeIfPresent(String.self, forKey: .className) ?? ""
        department = try c.decodeIfPresent(String.self, forKey: .department) ?? ""
        major = try c.decodeIfPresent(String.self, forKey: .major) ?? ""
        grade = try c.decodeIfPresent(String.self, forKey: .grade) ?? ""
    }
}

/// 一次同步得到的完整课表快照。
struct CachedSchedule: Codable, Hashable {
    var xnm: Int
    var term: Int
    var fetchedAt: Int64
    var student: StudentInfo
    var courses: [CourseBlock]
    /// 这份课表从哪个教务地址抓回来的。
    /// 用户可能在学习页把「教务地址」切到别的学校查成绩，课表仍是旧学校的缓存；
    /// 来源跟着数据走，换设置不会污染已有课表。老缓存没有此字段时为空串。
    var baseUrl: String

    var isEmpty: Bool { courses.isEmpty }

    init(
        xnm: Int = 0, term: Int = 1, fetchedAt: Int64 = 0,
        student: StudentInfo = StudentInfo(),
        courses: [CourseBlock] = [],
        baseUrl: String = ""
    ) {
        self.xnm = xnm
        self.term = term
        self.fetchedAt = fetchedAt
        self.student = student
        self.courses = courses
        self.baseUrl = baseUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        xnm = try c.decodeIfPresent(Int.self, forKey: .xnm) ?? 0
        term = try c.decodeIfPresent(Int.self, forKey: .term) ?? 1
        fetchedAt = try c.decodeIfPresent(Int64.self, forKey: .fetchedAt) ?? 0
        student = try c.decodeIfPresent(StudentInfo.self, forKey: .student) ?? StudentInfo()
        courses = try c.decodeIfPresent([CourseBlock].self, forKey: .courses) ?? []
        baseUrl = try c.decodeIfPresent(String.self, forKey: .baseUrl) ?? ""
    }
}

/// 单节课的作息时间（24 小时制）。
struct PeriodTime: Codable, Hashable, Identifiable {
    var period: Int
    var startHour: Int
    var startMinute: Int
    var endHour: Int
    var endMinute: Int

    var id: Int { period }

    var startText: String { String(format: "%02d:%02d", startHour, startMinute) }
    var endText: String { String(format: "%02d:%02d", endHour, endMinute) }
}

/// 用户手动添加的课程（本地，独立于教务同步数据，合并进课表显示）。
struct CustomCourse: Codable, Hashable, Identifiable {
    var name: String
    var place: String
    var teacher: String
    var dayOfWeek: Int
    var startPeriod: Int
    var endPeriod: Int
    var startWeek: Int
    var endWeek: Int
    var oddOnly: Bool
    var evenOnly: Bool

    var id: String {
        [name, String(dayOfWeek), String(startPeriod), String(endPeriod)].joined(separator: "|")
    }

    init(
        name: String, place: String = "", teacher: String = "",
        dayOfWeek: Int, startPeriod: Int, endPeriod: Int,
        startWeek: Int, endWeek: Int,
        oddOnly: Bool = false, evenOnly: Bool = false
    ) {
        self.name = name
        self.place = place
        self.teacher = teacher
        self.dayOfWeek = dayOfWeek
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.startWeek = startWeek
        self.endWeek = endWeek
        self.oddOnly = oddOnly
        self.evenOnly = evenOnly
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        place = try c.decodeIfPresent(String.self, forKey: .place) ?? ""
        teacher = try c.decodeIfPresent(String.self, forKey: .teacher) ?? ""
        dayOfWeek = try c.decode(Int.self, forKey: .dayOfWeek)
        startPeriod = try c.decode(Int.self, forKey: .startPeriod)
        endPeriod = try c.decode(Int.self, forKey: .endPeriod)
        startWeek = try c.decode(Int.self, forKey: .startWeek)
        endWeek = try c.decode(Int.self, forKey: .endWeek)
        oddOnly = try c.decodeIfPresent(Bool.self, forKey: .oddOnly) ?? false
        evenOnly = try c.decodeIfPresent(Bool.self, forKey: .evenOnly) ?? false
    }

    func toCourseBlock() -> CourseBlock {
        var weeks: [Int] = []
        if startWeek <= endWeek {
            for w in startWeek...endWeek {
                if oddOnly {
                    if w % 2 == 1 { weeks.append(w) }
                } else if evenOnly {
                    if w % 2 == 0 { weeks.append(w) }
                } else {
                    weeks.append(w)
                }
            }
        }
        return CourseBlock(
            name: name, place: place, teacher: teacher, campus: "",
            dayOfWeek: dayOfWeek, startPeriod: startPeriod, endPeriod: endPeriod,
            weeks: weeks, weeksText: ""
        )
    }
}

enum NoteKind: String, Codable, CaseIterable {
    case homework = "HOMEWORK"
    case note = "NOTE"
    case point = "POINT"

    var label: String {
        switch self {
        case .homework: return "作业"
        case .note: return "笔记"
        case .point: return "考点"
        }
    }
}

/// 课程笔记：同一门课下的作业 / 笔记 / 考点，用 kind 区分。
struct CourseNote: Codable, Hashable, Identifiable {
    var id: String
    var course: String
    var kind: NoteKind
    var content: String
    /// 图片的本地相对路径（复制进沙箱后再存，原图被删也不影响）。
    var images: [String]
    /// 可选提醒时间（epoch 毫秒）；nil 表示不提醒。
    var remindAt: Int64?
    var remindText: String
    var done: Bool
    var createdAt: Int64
    var updatedAt: Int64

    init(
        id: String, course: String, kind: NoteKind = .note, content: String = "",
        images: [String] = [], remindAt: Int64? = nil, remindText: String = "",
        done: Bool = false, createdAt: Int64 = 0, updatedAt: Int64 = 0
    ) {
        self.id = id
        self.course = course
        self.kind = kind
        self.content = content
        self.images = images
        self.remindAt = remindAt
        self.remindText = remindText
        self.done = done
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        course = try c.decode(String.self, forKey: .course)
        kind = try c.decodeIfPresent(NoteKind.self, forKey: .kind) ?? .note
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
        remindAt = try c.decodeIfPresent(Int64.self, forKey: .remindAt)
        remindText = try c.decodeIfPresent(String.self, forKey: .remindText) ?? ""
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
    }
}

/// 统计页「空闲时间块分析」：用户手动添加的事务占用（每周重复）。
/// startMin / endMin 为当日 0 点起的分钟数，[startMin, endMin) 视为被占用。
struct BusyBlock: Codable, Hashable, Identifiable {
    var id: Int64
    var title: String
    /// 1=周一 … 7=周日
    var dayOfWeek: Int
    var startMin: Int
    var endMin: Int
}

// MARK: - 默认作息

/// 学校作息时间表默认值。上限 10 节。
/// 注意这只是默认值：设置里已保存的时间表不会被覆盖。
func defaultPeriodTimes() -> [PeriodTime] {
    [
        PeriodTime(period: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 40),
        PeriodTime(period: 2, startHour: 8, startMinute: 45, endHour: 9, endMinute: 25),
        PeriodTime(period: 3, startHour: 9, startMinute: 35, endHour: 10, endMinute: 15),
        PeriodTime(period: 4, startHour: 10, startMinute: 25, endHour: 11, endMinute: 5),
        PeriodTime(period: 5, startHour: 11, startMinute: 10, endHour: 11, endMinute: 50),
        PeriodTime(period: 6, startHour: 14, startMinute: 30, endHour: 15, endMinute: 10),
        PeriodTime(period: 7, startHour: 15, startMinute: 15, endHour: 15, endMinute: 55),
        PeriodTime(period: 8, startHour: 16, startMinute: 5, endHour: 16, endMinute: 45),
        PeriodTime(period: 9, startHour: 16, startMinute: 50, endHour: 17, endMinute: 30),
        PeriodTime(period: 10, startHour: 19, startMinute: 30, endHour: 20, endMinute: 10),
    ]
}

// MARK: - 连堂合并

/// 分组键：课名 + 星期 + 教室 + 教师 + 校区 + 周次 + isOneOff。
private struct MergeKey: Hashable {
    let name: String
    let dayOfWeek: Int
    let place: String
    let teacher: String
    let campus: String
    let weeks: String
    let isOneOff: String
}

extension Array where Element == CourseBlock {
    /// 连堂合并：把「同一门课、同一天、节次相连」的几条合成一条。
    ///
    /// 教务下发的是单节粒度（1-2 节的课拆成 section="1" 和 "2" 两条），
    /// 直接渲染会让同一门课显示成上下两块，看起来像两门课。
    ///
    /// 必须先分组再扫描：同一格里可能躺着不同周次的课（第 1 节在第 10-11 周是
    /// 军事技能、在 3-8 周是大学英语1），只按 (星期, 节次) 相邻比较会合不上。
    /// 周次必须完全相等，否则单双周不同的两门课会被错误合并。
    func mergeContiguousCourses() -> [CourseBlock] {
        var order: [MergeKey] = []
        var groups: [MergeKey: [CourseBlock]] = [:]

        for b in self {
            let key = MergeKey(
                name: b.name,
                dayOfWeek: b.dayOfWeek,
                place: b.place,
                teacher: b.teacher,
                campus: b.campus,
                weeks: b.weeks.map { String($0) }.joined(separator: ","),
                isOneOff: b.isOneOff ? "true" : "false"
            )
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(b)
        }

        var merged: [CourseBlock] = []
        for key in order {
            guard let group = groups[key] else { continue }
            var out: [CourseBlock] = []
            for b in group.sorted(by: { $0.startPeriod < $1.startPeriod }) {
                if var last = out.last, b.startPeriod == last.endPeriod + 1 {
                    last.endPeriod = b.endPeriod
                    out[out.count - 1] = last
                } else {
                    out.append(b)
                }
            }
            merged.append(contentsOf: out)
        }

        return merged.sorted { a, b in
            if a.dayOfWeek != b.dayOfWeek { return a.dayOfWeek < b.dayOfWeek }
            if a.startPeriod != b.startPeriod { return a.startPeriod < b.startPeriod }
            return a.name < b.name
        }
    }
}
