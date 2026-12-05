import SwiftUI

/// 主 Tab：日程 / 发现 / 我的。
///
/// 对照 Android 侧 `ui/navigation` + `resolveTabs`：那边支持用户自定义底部栏，
/// iOS 先固定三个，等设置页做完再考虑可配置。
struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            ScheduleView()
                .tabItem { Label("日程", systemImage: "calendar") }

            DiscoverView()
                .tabItem { Label("发现", systemImage: "sparkles") }

            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
    }
}

/// 发现页：把还没移植的模块先列出来，避免用户以为功能丢了。
struct DiscoverView: View {
    private struct Entry: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let icon: String
        let ready: Bool
    }

    private let entries: [Entry] = [
        Entry(title: "成绩查询", subtitle: "绩点、加权、分数分布", icon: "chart.bar.doc.horizontal", ready: false),
        Entry(title: "考试安排", subtitle: "考场、座位、倒计时", icon: "calendar.badge.clock", ready: false),
        Entry(title: "学习通", subtitle: "通知中心、作业提交", icon: "graduationcap", ready: false),
        Entry(title: "U净洗衣", subtitle: "洗衣机、饮水、洗浴、吹风", icon: "washer", ready: false),
        Entry(title: "座位预约", subtitle: "场馆、楼层、座位图", icon: "chair.lounge", ready: false),
        Entry(title: "宿舍电费", subtitle: "余额、充值、用电曲线", icon: "bolt", ready: false),
        Entry(title: "考研院校库", subtitle: "院校、专业、招生计划", icon: "books.vertical", ready: true),
    ]

    var body: some View {
        NavigationStack {
            List(entries) { entry in
                HStack(spacing: 12) {
                    Image(systemName: entry.icon)
                        .frame(width: 26)
                        .foregroundStyle(entry.ready ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                        Text(entry.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !entry.ready {
                        Text("待移植")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("发现")
        }
    }
}

/// 我的：账户信息、同步、退出。设置项等后续移植。
struct ProfileView: View {
    @Environment(AppModel.self) private var model

    private var presetName: String {
        schoolPresets.first { $0.baseUrl == model.settings.baseUrl }?.name
            ?? model.settings.baseUrl
    }

    var body: some View {
        NavigationStack {
            List {
                Section("账户") {
                    LabeledContent("学号", value: model.settings.account)
                    LabeledContent("学校", value: presetName)
                    if let student = model.schedule?.student, !student.name.isEmpty {
                        LabeledContent("姓名", value: student.name)
                    }
                    if let schedule = model.schedule {
                        LabeledContent("当前课表", value: "\(schedule.xnm)-\(schedule.xnm + 1) 学年第 \(schedule.term) 学期")
                    }
                }

                Section("同步") {
                    Button {
                        model.startSync(captcha: nil)
                    } label: {
                        Label("立即重新同步", systemImage: "arrow.clockwise")
                    }
                    if case .syncing(let line) = model.phase {
                        LabeledContent("状态", value: line)
                            .font(.footnote)
                    }
                }

                Section("课表设置") {
                    Stepper(
                        "学期总周数：\(model.settings.termWeeks)",
                        value: Binding(
                            get: { model.settings.termWeeks },
                            set: { newValue in
                                model.updateSettings { $0.termWeeks = newValue }
                            }
                        ),
                        in: 4...30
                    )
                    Toggle(
                        "显示周末",
                        isOn: Binding(
                            get: { model.settings.showWeekend },
                            set: { newValue in
                                model.updateSettings { $0.showWeekend = newValue }
                            }
                        )
                    )
                }

                Section("上课提醒") {
                    Toggle(
                        "开启上课提醒",
                        isOn: Binding(
                            get: { model.settings.classReminderEnabled },
                            set: { newValue in
                                model.updateSettings { $0.classReminderEnabled = newValue }
                                if newValue {
                                    Task {
                                        _ = await ClassReminderScheduler.requestAuthorization()
                                        await model.rescheduleReminders()
                                    }
                                } else {
                                    Task { await ClassReminderScheduler.cancelAll() }
                                }
                            }
                        )
                    )
                    Stepper(
                        "课前提前：\(model.settings.classReminderAdvanceMinutes) 分钟",
                        value: Binding(
                            get: { model.settings.classReminderAdvanceMinutes },
                            set: { newValue in
                                model.updateSettings { $0.classReminderAdvanceMinutes = newValue }
                                Task { await model.rescheduleReminders() }
                            }
                        ),
                        in: 0...60,
                        step: 5
                    )
                    .disabled(!model.settings.classReminderEnabled)
                }

                Section {
                    Button(role: .destructive) {
                        model.signOut()
                    } label: {
                        Label("退出登录并清除本机数据", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .navigationTitle("我的")
        }
    }
}
