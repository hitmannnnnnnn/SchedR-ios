import SwiftUI

/// 学业统计：课程类型构成、学分、含金量。
///
/// 目前只做「类型画像」这一块；成绩分布、空闲时间块分析等后续补上。
struct StatsView: View {
    @Environment(AppModel.self) private var model

    private var portrait: CourseTypePortrait {
        CourseTypePortraitCalculator.compute(
            courses: model.allCourses,
            overrides: model.settings.courseMeta
        )
    }

    private var freeBlocks: FreeBlockAnalysis {
        FreeBlockCalculator.analyze(
            courses: model.allCourses,
            week: model.week,
            periodTimes: model.periodTimes,
            weekDays: model.visibleDays,
            busyBlocks: model.settings.busyBlocks
        )
    }

    private var health: HealthIndex {
        HealthIndexCalculator.compute(
            courses: model.allCourses,
            week: model.week,
            periodTimes: model.periodTimes,
            weekDays: model.visibleDays
        )
    }

    private var prison: PrisonIndex {
        PrisonIndexCalculator.compute(
            courses: model.allCourses,
            week: model.week,
            periodTimes: model.periodTimes,
            weekDays: model.visibleDays
        )
    }

    var body: some View {
        List {
            if portrait.isEmpty {
                ContentUnavailableView(
                    "同步课表后才有统计",
                    systemImage: "chart.pie",
                    description: Text("先到「我的」里同步一次课表")
                )
            } else {
                Section("总览") {
                    LabeledContent("总课时", value: "\(portrait.totalLessons) 节")
                    LabeledContent("总学分", value: format(portrait.totalCredits, 1))
                    LabeledContent("学分含金量", value: format(portrait.creditsGold, 1))
                    Text("含金量 = 总节数 ÷ 总学分，越高说明这门课越占时间")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("专业 / 公共占比") {
                    proportionBar
                    HStack {
                        Text("专业课 \(portrait.majorLessons) 节")
                        Spacer()
                        Text("其他 \(portrait.softLessons) 节")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Section("类型构成") {
                    ForEach(portrait.items) { item in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(color(for: item.type))
                                .frame(width: 8, height: 8)
                            Text(item.label)
                            Spacer()
                            Text("\(item.lessons) 节 · \(format(item.credits, 1)) 学分")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !freeBlocks.blocks.isEmpty {
                    freeBlockSection
                }

                healthSection

                prisonSection
            }
        }
        .navigationTitle("学业统计")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var healthSection: some View {
        let index = health
        return Section("作息健康（第 \(model.week) 周）") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(index.score)")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(index.level)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 2)

            LabeledContent("早餐", value: "\(index.breakfastTag) · \(index.breakfastMissRate)%")
            LabeledContent("熬夜", value: "\(index.nightRisk) · 最晚 \(index.latestEndText) 下课")
            LabeledContent(
                "喘息",
                value: "\(index.breathHalfDays)/\(index.totalHalfDays) 个半天"
            )
            if index.earlyDays > 0 {
                LabeledContent("早八天数", value: "\(index.earlyDays) 天")
            }

            Text(index.advice)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var prisonSection: some View {
        let index = prison
        return Section("课程坐牢指数") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(index.score)")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(index.level)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 2)

            LabeledContent("连堂段数（≥4 节）", value: "\(index.chain4Count) 段")
            LabeledContent(
                "最长连续",
                value: "\(index.maxContinuousText) · \(index.maxContinuousPeriods) 节"
            )
            LabeledContent(
                "坐牢天数",
                value: "上午 \(index.amPrisonDays) · 下午 \(index.pmPrisonDays) · 全天 \(index.fullPrisonDays)"
            )

            Text(index.roast)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var freeBlockSection: some View {
        let analysis = freeBlocks
        let topBlocks = Array(analysis.blocks.sorted { $0.minutes > $1.minutes }.prefix(6))
        return Section("空闲时间（第 \(model.week) 周）") {
            LabeledContent("每日平均空闲", value: "\(analysis.avgFreeMinutes) 分钟")
            LabeledContent(
                "大段 · 短空闲 · 碎片",
                value: "\(analysis.bigCount) · \(analysis.shortCount) · \(analysis.fragCount)"
            )

            ForEach(topBlocks) { block in
                HStack(spacing: 8) {
                    Text(weekdayName(block.dayOfWeek))
                        .font(.caption.weight(.medium))
                        .frame(width: 30, alignment: .leading)
                    Text(block.timeText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let tag = block.tag {
                        Text(tag)
                            .font(.system(size: 9))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                    Text("\(block.minutes) 分")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Text("只统计 \(analysis.dayWindowStart / 60):00–\(analysis.dayWindowEnd / 60):\(String(format: "%02d", analysis.dayWindowEnd % 60)) 之间")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func weekdayName(_ day: Int) -> String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        guard (1...7).contains(day) else { return "—" }
        return names[day - 1]
    }

    private var proportionBar: some View {
        GeometryReader { geometry in
            let total = max(portrait.totalLessons, 1)
            let majorWidth = geometry.size.width * CGFloat(portrait.majorLessons) / CGFloat(total)
            HStack(spacing: 0) {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: majorWidth)
                Rectangle()
                    .fill(Color.secondary.opacity(0.35))
            }
            .clipShape(Capsule())
        }
        .frame(height: 10)
    }

    private func format(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }

    private func color(for type: String) -> Color {
        switch type {
        case CourseType.major: return .accentColor
        case CourseType.pub: return .blue
        case CourseType.ele: return .orange
        case CourseType.exp: return .purple
        default: return .secondary
        }
    }
}

#Preview {
    NavigationStack { StatsView() }
}
