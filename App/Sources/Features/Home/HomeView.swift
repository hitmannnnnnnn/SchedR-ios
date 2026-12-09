import SwiftUI
import UIKit

/// 首页：开屏第一页，只做「今天还剩什么课」「宿舍还有多少电」「常用功能入口」。
///
/// 刻意不堆信息：参照用户给的 XDYou 主页，一屏看完全部摘要，
/// 每张卡点进去才展开细节。所有数字都来自本机已有数据源，
/// 拿不到就明说（例如没绑定电费房间时写「未绑定」，不显示 0 度冒充）。
struct HomeView: View {
    @Environment(AppModel.self) private var model

    @State private var power = PowerConfig()
    @State private var now = Date()

    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    agendaCard
                    powerCard
                    functionGrid
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .navigationTitle("校园信息")
            .navigationBarTitleDisplayMode(.large)
            .onAppear { power = PowerStore().load(); now = Date() }
            .onReceive(ticker) { now = $0; power = PowerStore().load() }
        }
    }

    // MARK: - 今日日程

    private var todayCourses: [CourseBlock] {
        let weekday = Self.mondayBasedWeekday(now)
        return model.currentCourses
            .filter { $0.dayOfWeek == weekday }
            .filter { course in
                guard let time = timeRange(of: course) else { return true }
                return time.end > AgendaBuilder.minutes(of: now)
            }
            .sorted { $0.startPeriod < $1.startPeriod }
    }

    private var agendaCard: some View {
        NavigationLink {
            AgendaView(embedded: true)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "calendar")
                        .font(.largeTitle)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(todayCourses.isEmpty ? "今天没有课了" : "今天还有 \(todayCourses.count) 个日程")
                            .font(.title3.weight(.semibold))
                        Text(Self.dayLine(now, week: model.week))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }

                if todayCourses.isEmpty {
                    Text(model.isLoggedIn ? "没有后续课程。" : "还没有课表，先到「我的」同步一次。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(todayCourses.prefix(3)) { course in
                        courseRow(course)
                    }
                    if todayCourses.count > 3 {
                        Text("还有 \(todayCourses.count - 3) 个")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func courseRow(_ course: CourseBlock) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.accentColor)
                .frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(course.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(course.place)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let time = timeRange(of: course) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(AgendaBuilder.clock(time.start))
                    Text(AgendaBuilder.clock(time.end))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 电费

    private var powerCard: some View {
        NavigationLink {
            PowerView()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bolt.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(power.battery.isEmpty ? "未读取电费" : "余额 \(power.battery)")
                        .font(.title3.weight(.semibold))
                    Text(power.meterAt > 0
                         ? "最后一次读表：\(Self.dayText(power.meterAt))"
                         : (power.bound ? "点进去刷新一次" : "还没绑定宿舍房间"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 功能格子

    private var functionGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 14) {
            gridLink("空闲教室", icon: "door.left.hand.open") { FreeClassroomView() }
            gridLink("座位预约", icon: "chair.lounge") { SeatListView() }
            gridLink("喝水", icon: "drop.fill") { UJingServiceView(destination: .water) }
            gridLink("洗澡", icon: "shower.fill") { UJingServiceView(destination: .shower) }
            gridLink("好友课表", icon: "person.2") { FriendsView() }
            gridLink("扫一扫", icon: "qrcode.viewfinder") { ScannerView() }
            gridLink("快递取件", icon: "shippingbox") { ExpressView() }
        }
    }

    private func gridLink<Destination: View>(
        _ title: String, icon: String, @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 32))
                    .foregroundStyle(Color.accentColor)
                    .frame(height: 42)
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: .infinity)
            .frame(minHeight: 150)
            .aspectRatio(1, contentMode: .fit)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 工具

    /// 某节课的开始/结束分钟数；节次超出作息表时返回 nil（不编时间）。
    private func timeRange(of course: CourseBlock) -> (start: Int, end: Int)? {
        let times = model.periodTimes
        let first = course.startPeriod - 1
        let last = course.endPeriod - 1
        guard first >= 0, first < times.count, last >= 0, last < times.count else { return nil }
        let start = times[first].startHour * 60 + times[first].startMinute
        let end = times[last].endHour * 60 + times[last].endMinute
        return (start, end)
    }

    /// Calendar 的 weekday 是 1=周日；课表用 1=周一。
    static func mondayBasedWeekday(_ date: Date, calendar: Calendar = .current) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return (weekday + 5) % 7 + 1
    }

    static func dayLine(_ date: Date, week: Int) -> String {
        let calendar = Calendar.current
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let weekday = mondayBasedWeekday(date, calendar: calendar)
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let name = names[max(0, min(names.count - 1, weekday - 1))]
        let weekText = week > 0 ? " 第 \(week) 周" : ""
        return "\(month)月\(day)日 \(name)\(weekText)"
    }

    static func dayText(_ millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }
}
