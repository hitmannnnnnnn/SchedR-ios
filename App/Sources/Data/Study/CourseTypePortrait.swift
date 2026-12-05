import Foundation

/// 课程类型画像：一周上多少节、多少学分、专业课与水课的比例。
///
/// 对应 Kotlin `StatsCalculator.typePortrait`。规则要留意：
///  · 同一门课可能被教务拆成多条（不同节次/不同周次），先按课名聚合；
///  · 学分优先用用户手动填的 `CourseMeta.credits`，没填就按「每周节数」估算；
///  · 类型优先用 `CourseMeta.type`，没填就按课名推断；
///  · 「学分含金量」= 总节数 / 总学分，用来衡量这门课占多少时间拿多少分。
struct CourseTypeStat: Equatable, Identifiable {
    var type: String
    var lessons: Int
    var credits: Double

    var id: String { type }
    var label: String { CourseType.label(type) }
}

struct CourseTypePortrait: Equatable {
    var items: [CourseTypeStat] = []
    var totalLessons: Int = 0
    var totalCredits: Double = 0
    var majorLessons: Int = 0
    var softLessons: Int = 0
    /// 学分含金量：总节数 / 总学分
    var creditsGold: Double = 0

    var isEmpty: Bool { items.isEmpty }
}

enum CourseTypePortraitCalculator {

    /// 每周节数 = 结束节 - 开始节 + 1
    static func lessons(_ course: CourseBlock) -> Int {
        max(course.endPeriod - course.startPeriod + 1, 0)
    }

    static func compute(
        courses: [CourseBlock],
        overrides: [String: CourseMeta] = [:]
    ) -> CourseTypePortrait {
        // 1) 按课名聚合
        struct Aggregate {
            var lessonsPerWeek: Int
            var weeks: Int
            var type: String
            var credits: Double
        }

        var byName: [String: Aggregate] = [:]
        var order: [String] = []

        for course in courses {
            let meta = overrides[course.name]
            let perWeek = lessons(course)
            let type = meta?.type ?? CourseType.infer(course.name)
            let weeks = course.weeks.count

            if var current = byName[course.name] {
                let explicitCredits = meta?.credits ?? 0
                current.lessonsPerWeek += perWeek
                current.weeks = max(current.weeks, weeks)
                current.type = meta?.type ?? current.type
                current.credits = explicitCredits > 0
                    ? explicitCredits
                    : current.credits + Double(perWeek)
                byName[course.name] = current
            } else {
                let explicitCredits = meta?.credits ?? 0
                byName[course.name] = Aggregate(
                    lessonsPerWeek: perWeek,
                    weeks: weeks,
                    type: type,
                    credits: explicitCredits > 0 ? explicitCredits : Double(perWeek)
                )
                order.append(course.name)
            }
        }

        // 2) 按类型汇总
        var items: [CourseTypeStat] = []
        var totalLessons = 0
        var totalCredits = 0.0
        var majorLessons = 0
        var softLessons = 0

        for name in order {
            guard let aggregate = byName[name] else { continue }
            let total = aggregate.lessonsPerWeek * aggregate.weeks

            if let index = items.firstIndex(where: { $0.type == aggregate.type }) {
                items[index].lessons += total
                items[index].credits += aggregate.credits
            } else {
                items.append(
                    CourseTypeStat(
                        type: aggregate.type,
                        lessons: total,
                        credits: aggregate.credits
                    )
                )
            }

            totalLessons += total
            totalCredits += aggregate.credits
            if aggregate.type == CourseType.major {
                majorLessons += total
            } else {
                softLessons += total
            }
        }

        return CourseTypePortrait(
            items: items.sorted { $0.lessons > $1.lessons },
            totalLessons: totalLessons,
            totalCredits: totalCredits,
            majorLessons: majorLessons,
            softLessons: softLessons,
            creditsGold: totalCredits > 0 ? Double(totalLessons) / totalCredits : 0
        )
    }
}
