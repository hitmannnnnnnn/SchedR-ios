import Foundation

/// 作息健康指数。
///
/// 三个维度加权：早餐 35 分、熬夜 35 分、喘息 30 分。
struct HealthIndex: Equatable {
    /// 有早八课的天数 / 周总天数 × 100
    var breakfastMissRate: Int
    var earlyDays: Int
    /// 参与统计的总天数（5 或 7，跟随「显示周末」设置）
    var weekDays: Int
    /// 早餐达人 / 偶尔赶时间 / 早餐绝缘体
    var breakfastTag: String
    /// 本周最晚下课时间（分钟）
    var latestEndMin: Int?
    var latestEndText: String
    /// 最晚那天的星期（0=周一）。上游就是这么存 0 起，保持一致
    var latestDay: Int?
    /// 低风险 / 中风险 / 高风险
    var nightRisk: String
    /// 0 低 1 中 2 高
    var nightRiskLevel: Int
    var earliestStartMin: Int?
    var earliestStartText: String
    /// 完整上午或下午无课的数量
    var breathHalfDays: Int
    var totalHalfDays: Int
    var score: Int
    var level: String
    var advice: String

    static let empty = HealthIndex(
        breakfastMissRate: 0, earlyDays: 0, weekDays: 0, breakfastTag: "",
        latestEndMin: nil, latestEndText: "--:--", latestDay: nil,
        nightRisk: "", nightRiskLevel: 0,
        earliestStartMin: nil, earliestStartText: "--:--",
        breathHalfDays: 0, totalHalfDays: 0,
        score: 0, level: "", advice: ""
    )
}

enum HealthIndexCalculator {

    /// 早八判定阈值：开始钟点早于 08:30 即算（兼容用户自定义作息表）
    static let earlyLimit = 8 * 60 + 30

    static func clockText(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    static func compute(
        courses: [CourseBlock],
        week: Int,
        periodTimes: [PeriodTime],
        weekDays: Int = 7
    ) -> HealthIndex {
        let weekCourses = courses.filter { $0.coversWeek(week) }
        let days = min(max(weekDays, 1), 7)
        let totalHalf = days * 2

        if weekCourses.isEmpty {
            return HealthIndex(
                breakfastMissRate: 0, earlyDays: 0, weekDays: days,
                breakfastTag: "早餐自由",
                latestEndMin: nil, latestEndText: "--:--", latestDay: nil,
                nightRisk: "无风险", nightRiskLevel: 0,
                earliestStartMin: nil, earliestStartText: "--:--",
                breathHalfDays: totalHalf, totalHalfDays: totalHalf,
                score: 100, level: "假期模式",
                advice: "本周没课，睡到自然醒就是最好的养生。"
            )
        }

        // MARK: 早餐缺失率

        var earlyDaySet = Set<Int>()
        for course in weekCourses where course.dayOfWeek <= days {
            let start = FreeBlockCalculator.periodStartMin(periodTimes, period: course.startPeriod)
            if start < earlyLimit { earlyDaySet.insert(course.dayOfWeek) }
        }
        let earlyDays = earlyDaySet.count
        // 整数四舍五入：上游是 (earlyDays*100 + days/2) / days
        let missRate = (earlyDays * 100 + days / 2) / days
        let breakfastTag: String
        if missRate <= 20 {
            breakfastTag = "早餐达人"
        } else if missRate <= 50 {
            breakfastTag = "偶尔赶时间"
        } else {
            breakfastTag = "早餐绝缘体"
        }

        // MARK: 最晚下课 / 最早开课

        var latestEnd = -1
        var latestDay: Int?
        var earliestStart = Int.max
        for course in weekCourses where course.dayOfWeek <= days {
            let end = FreeBlockCalculator.periodEndMin(periodTimes, period: course.endPeriod)
            if end > latestEnd {
                latestEnd = end
                latestDay = course.dayOfWeek - 1
            }
            let start = FreeBlockCalculator.periodStartMin(periodTimes, period: course.startPeriod)
            if start < earliestStart { earliestStart = start }
        }
        if earliestStart == Int.max { earliestStart = -1 }

        // 20:00 前低风险；20:00–21:00 中风险；21:00 及以后高风险
        let nightRiskLevel: Int
        if latestEnd < 20 * 60 {
            nightRiskLevel = 0
        } else if latestEnd < 21 * 60 {
            nightRiskLevel = 1
        } else {
            nightRiskLevel = 2
        }
        let nightRisk = ["低风险", "中风险", "高风险"][nightRiskLevel]

        // MARK: 喘息半天

        var breath = 0
        for day in 1...days {
            let dayCourses = weekCourses.filter { $0.dayOfWeek == day }
            let morningHas = dayCourses.contains {
                FreeBlockCalculator.periodStartMin(periodTimes, period: $0.startPeriod) < 12 * 60
            }
            let afternoonHas = dayCourses.contains {
                let start = FreeBlockCalculator.periodStartMin(periodTimes, period: $0.startPeriod)
                return start >= 12 * 60 && start < 18 * 60
            }
            if !morningHas { breath += 1 }
            if !afternoonHas { breath += 1 }
        }

        // MARK: 三项打分

        let breakfastScore: Double
        if missRate <= 20 {
            breakfastScore = 35.0
        } else if missRate <= 50 {
            breakfastScore = 35.0 - Double(missRate - 20) * 17.0 / 30.0
        } else {
            let penalty = Double(min(missRate - 50, 50)) * 18.0 / 50.0
            breakfastScore = max(18.0 - penalty, 0.0)
        }

        let nightScore: Double
        switch nightRiskLevel {
        case 0:
            nightScore = 35.0
        case 1:
            nightScore = 26.0
        default:
            let over = Double(min(max(latestEnd - 21 * 60, 0), 120)) * 10.0 / 120.0
            nightScore = max(18.0 - over, 6.0)
        }

        // 空闲半天占比达到 50% 即拿满 30 分
        let breathScore = min(Double(breath) * 60.0 / Double(totalHalf), 30.0)
        let score = min(max(Int(breakfastScore + nightScore + breathScore), 0), 100)

        let level: String
        if score >= 82 {
            level = "作息标兵"
        } else if score >= 66 {
            level = "还算养生"
        } else if score >= 50 {
            level = "勉强活着"
        } else if score >= 34 {
            level = "亚健康预警"
        } else {
            level = "修仙预备役"
        }

        // MARK: 建议：优先补最拉胯的一项

        var weakest = "几乎没有喘息的半天"
        if breakfastScore / 35.0 <= nightScore / 35.0,
           breakfastScore / 35.0 <= breathScore / 30.0 {
            weakest = "早餐"
        } else if nightScore / 35.0 <= breathScore / 30.0 {
            weakest = "晚课收得太晚"
        }

        let advice: String
        if nightRiskLevel == 2 && missRate > 50 {
            advice = "又早起又晚归，身体不是这么造的。晚上那节课下课后别再刷手机，明早那顿饭真别省。"
        } else if nightRiskLevel == 2 {
            advice = "最晚要熬到 \(clockText(latestEnd)) 才下课，回寝室早点躺下，把觉补回来比什么都强。"
        } else if missRate > 50 {
            advice = "一周 \(earlyDays) 天早八（最早 \(clockText(earliestStart))），前一晚把早餐备好，边走边啃也比空着强。"
        } else if breath <= days / 2 {
            advice = "半天几乎排满，一周只有 \(breath) 个半天能喘气。找个小半天出去透口气，别把自己焊在教室里。"
        } else if score >= 82 {
            advice = "堪称养生范本：早饭吃得上、\(clockText(latestEnd)) 就能收工、还有 \(breath) 个半天自由支配。"
        } else {
            advice = "整体还行，主要短板是「\(weakest)」，稍微挪一挪就更舒服了。"
        }

        return HealthIndex(
            breakfastMissRate: missRate,
            earlyDays: earlyDays,
            weekDays: days,
            breakfastTag: breakfastTag,
            latestEndMin: latestEnd >= 0 ? latestEnd : nil,
            latestEndText: latestEnd >= 0 ? clockText(latestEnd) : "--:--",
            latestDay: latestDay,
            nightRisk: nightRisk,
            nightRiskLevel: nightRiskLevel,
            earliestStartMin: earliestStart >= 0 ? earliestStart : nil,
            earliestStartText: earliestStart >= 0 ? clockText(earliestStart) : "--:--",
            breathHalfDays: breath,
            totalHalfDays: totalHalf,
            score: score,
            level: level,
            advice: advice
        )
    }
}
