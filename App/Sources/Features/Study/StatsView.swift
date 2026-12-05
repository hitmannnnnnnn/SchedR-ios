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
            }
        }
        .navigationTitle("学业统计")
        .navigationBarTitleDisplayMode(.inline)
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
