import Foundation

/// 「课程坐牢指数」：连堂段数 + 最长连续时长 + 坐牢天数 → 0-100。
struct PrisonIndex: Equatable {
    /// 每周 4 节及以上连堂的段数
    var chain4Count: Int
    /// 单天最长连续上课时长（分钟，已扣除午休）
    var maxContinuousMinutes: Int
    var maxContinuousText: String
    /// 最长那天的星期（0=周一）
    var maxContinuousDay: Int?
    var maxContinuousPeriods: Int
    var amPrisonDays: Int
    var pmPrisonDays: Int
    var fullPrisonDays: Int
    /// 逐天分类：0 无课 / 1 有课但不坐牢 / 2 上午坐牢 / 3 下午坐牢 / 4 全天坐牢
    var dayFlags: [Int]
    var score: Int
    var level: String
    var roast: String

    static let dayFree = 0
    static let dayBusy = 1
    static let dayAm = 2
    static let dayPm = 3
    static let dayFull = 4

    static let empty = PrisonIndex(
        chain4Count: 0, maxContinuousMinutes: 0, maxContinuousText: "0 分钟",
        maxContinuousDay: nil, maxContinuousPeriods: 0,
        amPrisonDays: 0, pmPrisonDays: 0, fullPrisonDays: 0,
        dayFlags: [], score: 0, level: "", roast: ""
    )
}

enum PrisonIndexCalculator {

    private static let dayNames = ["一", "二", "三", "四", "五", "六", "日"]

    static func durationText(_ minutes: Int) -> String {
        if minutes <= 0 { return "0 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
    }

    static func compute(
        courses: [CourseBlock],
        week: Int,
        periodTimes: [PeriodTime],
        weekDays: Int = 7
    ) -> PrisonIndex {
        let weekCourses = courses.filter { $0.coversWeek(week) }
        let days = min(max(weekDays, 1), 7)

        if weekCourses.isEmpty {
            return PrisonIndex(
                chain4Count: 0, maxContinuousMinutes: 0, maxContinuousText: "0 分钟",
                maxContinuousDay: nil, maxContinuousPeriods: 0,
                amPrisonDays: 0, pmPrisonDays: 0, fullPrisonDays: 0,
                dayFlags: Array(repeating: PrisonIndex.dayFree, count: days),
                score: 0, level: "自由人",
                roast: "本周没课，铁窗也关不住你，尽情享受放风时光。"
            )
        }

        // 午休窗口由作息表反推，用户改了作息表也能自适应
        let morningEnds = periodTimes
            .filter { $0.startHour * 60 + $0.startMinute < 12 * 60 }
            .map { $0.endHour * 60 + $0.endMinute }
        let afternoonStarts = periodTimes
            .filter {
                let start = $0.startHour * 60 + $0.startMinute
                return start >= 12 * 60 && start < 18 * 60
            }
            .map { $0.startHour * 60 + $0.startMinute }

        let lunchStart = morningEnds.max() ?? 12 * 60
        let lunchEnd = afternoonStarts.min() ?? 14 * 60
        let hasLunch = (lunchEnd - lunchStart) >= 30

        var chain4 = 0
        var maxMinutes = 0
        var maxPeriods = 0
        var maxDay: Int?
        var amDays = 0
        var pmDays = 0
        var fullDays = 0
        var flags: [Int] = []

        for day in 1...days {
            let list = weekCourses
                .filter { $0.dayOfWeek == day }
                .sorted { $0.startPeriod < $1.startPeriod }

            if list.isEmpty {
                flags.append(PrisonIndex.dayFree)
                continue
            }

            // 合并重叠 / 紧邻的区间（按节次判断）
            var segments: [(start: Int, end: Int)] = []
            var currentStart = list[0].startPeriod
            var currentEnd = list[0].endPeriod
            for index in 1..<list.count {
                let course = list[index]
                if course.startPeriod <= currentEnd + 1 {
                    currentEnd = max(currentEnd, course.endPeriod)
                } else {
                    segments.append((currentStart, currentEnd))
                    currentStart = course.startPeriod
                    currentEnd = course.endPeriod
                }
            }
            segments.append((currentStart, currentEnd))

            var dayMaxMinutes = 0
            var dayMaxPeriods = 0
            for segment in segments {
                let periodCount = segment.end - segment.start + 1
                if periodCount >= 4 { chain4 += 1 }

                let start = FreeBlockCalculator.periodStartMin(periodTimes, period: segment.start)
                let end = FreeBlockCalculator.periodEndMin(periodTimes, period: segment.end)
                var duration = max(end - start, 0)

                if hasLunch {
                    let overlap = min(end, lunchEnd) - max(start, lunchStart)
                    if overlap > 0 { duration -= overlap }
                }

                if duration > dayMaxMinutes {
                    dayMaxMinutes = duration
                    dayMaxPeriods = periodCount
                }
            }

            if dayMaxMinutes > maxMinutes {
                maxMinutes = dayMaxMinutes
                maxPeriods = dayMaxPeriods
                maxDay = day - 1
            }

            func longestRun(from: Int, to: Int) -> Int {
                var best = 0
                for segment in segments {
                    var run = 0
                    for period in segment.start...segment.end {
                        let start = FreeBlockCalculator.periodStartMin(periodTimes, period: period)
                        if start >= from && start < to {
                            run += 1
                            if run > best { best = run }
                        } else {
                            run = 0
                        }
                    }
                }
                return best
            }

            let amLock = longestRun(from: 0, to: 12 * 60) >= 4
            let pmLock = longestRun(from: 12 * 60, to: 18 * 60) >= 4

            if amLock { amDays += 1 }
            if pmLock { pmDays += 1 }
            if amLock && pmLock { fullDays += 1 }

            if amLock && pmLock {
                flags.append(PrisonIndex.dayFull)
            } else if amLock {
                flags.append(PrisonIndex.dayAm)
            } else if pmLock {
                flags.append(PrisonIndex.dayPm)
            } else {
                flags.append(PrisonIndex.dayBusy)
            }
        }

        // 连堂 40% + 时长 35% + 坐牢天数 25%（全天坐牢在天数项计 2 次）
        let chainScore = min(Double(chain4) * 100.0 / 6.0, 100.0)
        let durScore = min(max((Double(maxMinutes) - 90.0) / 150.0 * 100.0, 0.0), 100.0)
        let dayScore = min(Double(amDays + pmDays) * 100.0 / 6.0, 100.0)
        let score = min(max(
            Int(chainScore * 0.40 + durScore * 0.35 + dayScore * 0.25), 0
        ), 100)

        let level: String
        if score >= 85 {
            level = "终身监禁"
        } else if score >= 70 {
            level = "重刑犯"
        } else if score >= 52 {
            level = "有期徒刑"
        } else if score >= 32 {
            level = "取保候审"
        } else if score >= 15 {
            level = "缓刑观察"
        } else {
            level = "自由人"
        }

        let dayText = maxDay.map { "周\(dayNames[$0])" } ?? "本周"
        let roast: String
        if score >= 85 {
            roast = "这已经不是上课，是服刑。\(dayText) 连着 \(maxPeriods) 节不让走，建议直接在教室搭个铺。"
        } else if score >= 70 {
            roast = "\(dayText) 一天坐穿 \(maxPeriods) 节（\(durationText(maxMinutes))），铁窗泪提前流干了。"
        } else if fullDays > 0 {
            roast = "有 \(fullDays) 天被上午下午两头封死，记得提前囤好干粮和水，放风时间另算。"
        } else if score >= 52 {
            roast = "上午下午轮着坐，一周 \(chain4) 段连堂，屁股和椅子之间已经产生感情了。"
        } else if amDays > 0 && pmDays == 0 {
            roast = "\(amDays) 天上午直接焊死在座位上，好在下午还能放放风。"
        } else if pmDays > 0 && amDays == 0 {
            roast = "\(pmDays) 天下午连轴转，上午倒是可以睡个懒觉，血赚。"
        } else if score >= 15 {
            roast = "一周就 \(chain4) 段连堂，这叫劳逸结合，谈不上坐牢。"
        } else {
            roast = "几乎没有连堂，你自由得像风，教室的门根本关不住你。"
        }

        return PrisonIndex(
            chain4Count: chain4,
            maxContinuousMinutes: maxMinutes,
            maxContinuousText: durationText(maxMinutes),
            maxContinuousDay: maxDay,
            maxContinuousPeriods: maxPeriods,
            amPrisonDays: amDays,
            pmPrisonDays: pmDays,
            fullPrisonDays: fullDays,
            dayFlags: flags,
            score: score,
            level: level,
            roast: roast
        )
    }
}
