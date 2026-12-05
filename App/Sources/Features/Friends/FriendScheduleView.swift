import SwiftUI

/// 查看某位好友的课表。
///
/// 渲染复用主课表的 `TimetableGrid`，只是数据换成对方的课；
/// 对方学校的作息（`periodTimes`）来自抓取结果，缺省时回落到本机作息。
struct FriendScheduleView: View {
    let friend: Friend

    @State private var week: Int = 1
    @State private var selected: CourseBlock?
    @State private var loaded = false

    private var periods: [PeriodTime] {
        friend.periodTimes.isEmpty ? defaultPeriodTimes() : friend.periodTimes
    }

    private var weekCount: Int {
        let maxWeek = friend.courses.flatMap(\.weeks).max() ?? 16
        return max(1, min(maxWeek, 30))
    }

    private var courses: [CourseBlock] {
        friend.courses.filter { $0.coversWeek(week) }
    }

    private var rows: Int {
        max(8, courses.map(\.endPeriod).max() ?? 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if friend.courses.isEmpty {
                ContentUnavailableView(
                    "还没有抓到课表",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text("回到好友列表重新抓取一次")
                )
                .frame(maxHeight: .infinity)
            } else if courses.isEmpty {
                ContentUnavailableView(
                    "这一周没有课",
                    systemImage: "calendar",
                    description: Text("换一周看看")
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    TimetableGrid(
                        courses: courses,
                        days: 7,
                        rows: rows,
                        periodTimes: periods,
                        onSelect: { selected = $0 }
                    )
                    .padding(.horizontal, 8)
                    .padding(.bottom, 24)
                }
            }
        }
        .navigationTitle(friend.nickname.isEmpty ? friend.account : friend.nickname)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { course in
            FriendCourseSheet(course: course)
        }
        .task {
            guard !loaded else { return }
            loaded = true
            week = currentWeekGuess()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                week = max(1, week - 1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(week <= 1)

            Text("第 \(week) / \(weekCount) 周")
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .frame(minWidth: 120)

            Button {
                week = min(weekCount, week + 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(week >= weekCount)

            Spacer()

            if !friend.student.name.isEmpty {
                Text(friend.student.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// 对方课表没有「学期起始日」，只能按「有课的最早一周」当第 1 周。
    /// 这是不精确的估计，界面上用周切换兜底。
    private func currentWeekGuess() -> Int {
        let allWeeks = friend.courses.flatMap(\.weeks).sorted()
        return allWeeks.first ?? 1
    }
}

/// 好友课表的只读详情（不能隐藏、不能加备注 —— 那是别人的课）。
private struct FriendCourseSheet: View {
    @Environment(\.dismiss) private var dismiss
    let course: CourseBlock

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("时间", value: timeText)
                    if !course.place.isEmpty {
                        LabeledContent("地点", value: course.place)
                    }
                    if !course.teacher.isEmpty {
                        LabeledContent("教师", value: course.teacher)
                    }
                    if !course.weeksText.isEmpty {
                        LabeledContent("周次", value: course.weeksText)
                    }
                }
            }
            .navigationTitle(course.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var timeText: String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let day = (1...7).contains(course.dayOfWeek) ? names[course.dayOfWeek - 1] : "—"
        if course.startPeriod == course.endPeriod {
            return "\(day) 第 \(course.startPeriod) 节"
        }
        return "\(day) 第 \(course.startPeriod)-\(course.endPeriod) 节"
    }
}
