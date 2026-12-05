import Foundation

// MARK: - 与 Kotlin `data/UrpRepository.kt` 的 ScoreItem / ExamItem 对应

struct ScoreItem: Codable, Hashable, Identifiable {
    var course: String
    var score: String
    var credit: String
    var gpa: String
    var nature: String
    var teacher: String
    var term: String
    var code: String

    var id: String { "\(code)|\(course)|\(term)" }

    init(
        course: String = "", score: String = "", credit: String = "", gpa: String = "",
        nature: String = "", teacher: String = "", term: String = "", code: String = ""
    ) {
        self.course = course
        self.score = score
        self.credit = credit
        self.gpa = gpa
        self.nature = nature
        self.teacher = teacher
        self.term = term
        self.code = code
    }
}

struct ExamItem: Codable, Hashable, Identifiable {
    var course: String
    var timeText: String
    var place: String
    var seat: String
    var name: String
    var teacher: String
    var startAt: Int64

    var id: String { "\(course)|\(timeText)|\(place)" }
}

// MARK: - 成绩统计（与 Kotlin `ui/study/ScoreStats.kt` 逐条对应）

/// 成绩档位，用于列表配色与标签。
enum ScoreLevel: String {
    case excellent, good, middle, pass, fail, unknown

    var label: String {
        switch self {
        case .excellent: return "优秀"
        case .good: return "良好"
        case .middle: return "中等"
        case .pass: return "及格"
        case .fail: return "不及格"
        case .unknown: return "—"
        }
    }
}

/// 成绩统计。
///
/// 关键取舍（与 Android 侧一致）：
///  · 只统计**能解析成数字**的项。URP 里会出现「优秀/良好/合格/缓考/缺考」这类等级制，
///    当 0 分会把平均分拉垮，当 100 分又会虚高，所以整条排除在均分与及格率之外；
///  · 加权绩点用「学分 × 绩点」求和再除以总学分，无学分的一律跳过（不能按 1 算）；
///  · 及格线按 60，等级制不计入及格率分母。
struct ScoreStats: Equatable {
    var count: Int = 0
    /// 参与统计的总学分
    var totalCredit: Double = 0
    /// 学分加权平均分
    var weightedAverage: Double = 0
    /// 学分加权平均绩点；没有任何绩点数据时为 nil
    var weightedGpa: Double?
    /// 算术平均分（不计学分时用）
    var average: Double = 0
    var passCount: Int = 0
    var failCount: Int = 0
    /// 有成绩字符串但无法解析成数字的条数（等级制/缓考等）
    var unknownCount: Int = 0

    var passRate: Double {
        let judged = passCount + failCount
        return judged == 0 ? 0 : Double(passCount) * 100.0 / Double(judged)
    }

    var hasAny: Bool { count > 0 }
}

func scoreStatsOf(_ items: [ScoreItem]) -> ScoreStats {
    if items.isEmpty { return ScoreStats() }

    var creditSum = 0.0
    var weightedScoreSum = 0.0
    var scoreSum = 0.0
    var scoreCount = 0
    var gpaCreditSum = 0.0
    var gpaWeightedSum = 0.0
    var pass = 0
    var fail = 0
    var unknown = 0

    for item in items {
        guard let score = Double(item.score) else {
            // 等级制 / 缓考 / 缺考：不进均分，也不进及格率
            unknown += 1
            continue
        }

        scoreCount += 1
        scoreSum += score
        if score >= 60 { pass += 1 } else { fail += 1 }

        if let credit = Double(item.credit), credit > 0 {
            creditSum += credit
            weightedScoreSum += credit * score
            if let gpa = Double(item.gpa) {
                gpaCreditSum += credit
                gpaWeightedSum += credit * gpa
            }
        }
    }

    var stats = ScoreStats()
    stats.count = scoreCount
    stats.totalCredit = creditSum
    stats.weightedAverage = creditSum > 0 ? weightedScoreSum / creditSum : 0
    stats.weightedGpa = gpaCreditSum > 0 ? gpaWeightedSum / gpaCreditSum : nil
    stats.average = scoreCount > 0 ? scoreSum / Double(scoreCount) : 0
    stats.passCount = pass
    stats.failCount = fail
    stats.unknownCount = unknown
    return stats
}

/// 分数对应的档位文字，用于列表里的颜色与标签。
func scoreLevelOf(_ score: String) -> ScoreLevel {
    guard let value = Double(score) else { return .unknown }
    if value >= 90 { return .excellent }
    if value >= 80 { return .good }
    if value >= 70 { return .middle }
    if value >= 60 { return .pass }
    return .fail
}
