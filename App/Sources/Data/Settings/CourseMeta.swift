import Foundation

/// 课程类型（用户可在统计页手动调整）。教务不提供分类，只能按课名推断。
enum CourseType {
    static let major = "major"   // 专业课
    static let pub = "pub"       // 公共课
    static let ele = "ele"       // 选修课
    static let exp = "exp"       // 实验课

    static let labels: [String: String] = [
        major: "专业课",
        pub: "公共课",
        ele: "选修课",
        exp: "实验课",
    ]

    static let all: [String] = [major, pub, ele, exp]

    static func label(_ t: String) -> String { labels[t] ?? "专业课" }

    /// 按课名推断默认类型。顺序有意义：先判实验，再判公共，再判选修。
    static func infer(_ name: String) -> String {
        if name.containsAny(["实验", "实训", "上机"]) { return exp }
        if name.containsAny([
            "体育", "军事", "形势与政策", "劳动", "安全教育", "心理健康",
            "职业生涯", "就业指导", "美育", "军事理论",
        ]) { return pub }
        if name.containsAny(["选修", "通识", "美育鉴赏", "艺术鉴赏"]) { return ele }
        if name.containsAny([
            "思想政治", "马克思主义", "毛泽东", "习近平", "思想道德",
            "近现代史", "大学英语", "英语",
        ]) { return pub }
        return major
    }
}

private extension String {
    /// 等价 Kotlin 的 `Regex("a|b") in name`（任意一个命中即真）。
    func containsAny(_ needles: [String]) -> Bool {
        needles.contains { self.contains($0) }
    }
}

/// 每门课的本地标签：类型 / 学分 / 是否硬核课。
struct CourseMeta: Codable, Hashable {
    var type: String
    var credits: Double
    var isHard: Bool

    init(type: String = CourseType.major, credits: Double = 0.0, isHard: Bool = false) {
        self.type = type
        self.credits = credits
        self.isHard = isHard
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? CourseType.major
        credits = try c.decodeIfPresent(Double.self, forKey: .credits) ?? 0.0
        isHard = try c.decodeIfPresent(Bool.self, forKey: .isHard) ?? false
    }
}
