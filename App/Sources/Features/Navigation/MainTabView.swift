import SwiftUI

/// 主 Tab：日程 / 日程表 / 发现 / 我的。
///
/// 对照 Android 侧 `ui/navigation` + `resolveTabs`：那边支持用户自定义底部栏，
/// iOS 先固定四个，等设置页做完再考虑可配置。
struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            // 日程 = 今天的时间轴（对应上游 ui/agenda）
            AgendaView()
                .tabItem { Label("日程", systemImage: "clock") }

            // 日程表 = 整周网格（用户要求的叫法，和页面大标题一致）
            ScheduleView()
                .tabItem { Label("日程表", systemImage: "calendar") }

            DiscoverView()
                .tabItem { Label("发现", systemImage: "sparkles") }

            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
    }
}

/// 发现页：已移植的直接进，没移植的标「待移植」，避免用户以为功能丢了。
struct DiscoverView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("学业") {
                    NavigationLink {
                        ScoreView()
                    } label: {
                        DiscoverRow(icon: "chart.bar.doc.horizontal", title: "成绩查询",
                                    subtitle: "绩点、加权、及格率", ready: true)
                    }
                    NavigationLink {
                        ExamView()
                    } label: {
                        DiscoverRow(icon: "calendar.badge.clock", title: "考试安排",
                                    subtitle: "考场、座位、倒计时", ready: true)
                    }
                    NavigationLink {
                        StatsView()
                    } label: {
                        DiscoverRow(icon: "chart.pie", title: "学业统计",
                                    subtitle: "类型构成、学分、含金量", ready: true)
                    }
                    NavigationLink {
                        XuexitongView()
                    } label: {
                        DiscoverRow(icon: "graduationcap", title: "学习通",
                                    subtitle: "网页接入，登录状态由网站维护", ready: true)
                    }
                }

                Section("校园生活") {
                    NavigationLink {
                        FriendsView()
                    } label: {
                        DiscoverRow(icon: "person.2", title: "好友课表",
                                    subtitle: "用对方账号抓一份课表（需验证码）", ready: true)
                    }
                    NavigationLink {
                        UJingView()
                    } label: {
                        DiscoverRow(icon: "washer", title: "U净",
                                    subtitle: "洗衣、饮水、洗浴、吹风（未真机验证）", ready: true)
                    }
                    NavigationLink {
                        SeatListView()
                    } label: {
                        DiscoverRow(icon: "chair.lounge", title: "座位预约",
                                    subtitle: "查看当天空闲区域（需学习通登录）", ready: true)
                    }
                    NavigationLink {
                        PowerView()
                    } label: {
                        DiscoverRow(icon: "bolt", title: "宿舍电费",
                                    subtitle: "余额、缴费入口", ready: true)
                    }
                }

                Section("学习") {
                    NavigationLink {
                        KaoyanView()
                    } label: {
                        DiscoverRow(icon: "books.vertical", title: "考研院校库",
                                    subtitle: "院校、专业、招生计划", ready: true)
                    }
                    NavigationLink {
                        ScannerView()
                    } label: {
                        DiscoverRow(icon: "qrcode.viewfinder", title: "扫一扫",
                                    subtitle: "识别二维码 / 条形码", ready: true)
                    }
                }
            }
            .navigationTitle("发现")
        }
    }
}

private struct DiscoverRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let ready: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 26)
                .foregroundStyle(ready ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !ready {
                Text("待移植")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 我的：账户信息、同步、提醒、退出。
struct ProfileView: View {
    @Environment(AppModel.self) private var model

    @State private var confirmDump = false
    @State private var dumpResult: String?

    private var presetName: String {
        schoolPresets.first { $0.baseUrl == model.settings.baseUrl }?.name
            ?? model.settings.baseUrl
    }

    private var termStartText: String {
        guard model.settings.termStartEpochDay > 0 else { return "按校历推算" }
        let date = EpochDay.date(from: model.settings.termStartEpochDay)
        let formatter = DateFormatter()
        formatter.dateFormat = "M 月 d 日"
        return formatter.string(from: date)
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
                        LabeledContent(
                            "当前课表",
                            value: "\(schedule.xnm)-\(schedule.xnm + 1) 学年第 \(schedule.term) 学期"
                        )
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
                    NavigationLink {
                        SelfCheckView()
                    } label: {
                        Label("启动自检", systemImage: "stethoscope")
                    }
                    Button {
                        confirmDump = true
                    } label: {
                        Label("复制原始课表 JSON（排障）", systemImage: "doc.text.magnifyingglass")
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
                    NavigationLink {
                        PeriodTimesEditorView()
                    } label: {
                        LabeledContent(
                            "作息时间",
                            value: "\(model.settings.periodTimes().count) 节"
                        )
                    }
                    NavigationLink {
                        TermStartView()
                    } label: {
                        LabeledContent("学期起始日", value: termStartText)
                    }
                }

                Section("上课提醒") {
                    NavigationLink {
                        UpcomingRemindersView()
                    } label: {
                        Label("即将提醒", systemImage: "bell.badge")
                    }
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

                Section("课程显示") {
                    NavigationLink {
                        CustomCourseEditorView()
                    } label: {
                        Label("添加自定义课程", systemImage: "plus.circle")
                    }
                    NavigationLink {
                        HiddenCoursesView()
                    } label: {
                        LabeledContent(
                            "隐藏的课程",
                            value: "\(model.settings.hiddenCourses.count) 门"
                        )
                    }
                    NavigationLink {
                        BusyBlocksView()
                    } label: {
                        LabeledContent(
                            "每周固定事务",
                            value: "\(model.settings.busyBlocks.count) 项"
                        )
                    }
                    Toggle("标注法定节假日", isOn: Binding(
                        get: { model.settings.holidayMark },
                        set: { value in
                            model.updateSettings { $0.holidayMark = value }
                        }
                    ))
                    Toggle("标注调休补班", isOn: Binding(
                        get: { model.settings.holidayRestMark },
                        set: { value in
                            model.updateSettings { $0.holidayRestMark = value }
                        }
                    ))
                }

                Section("外观") {
                    Picker(
                        "主题",
                        selection: Binding(
                            get: { AppTheme.resolve(model.settings.themeMode) },
                            set: { theme in
                                model.updateSettings { $0.themeMode = theme.rawValue }
                            }
                        )
                    ) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(theme.label).tag(theme)
                        }
                    }
                }

                Section("数据") {
                    NavigationLink {
                        BackupView()
                    } label: {
                        Label("备份与恢复", systemImage: "externaldrive")
                    }
                }

                Section {
                    Button(role: .destructive) {
                        model.signOut()
                    } label: {
                        Label("退出登录并清除本机数据", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }

                Section {
                    Text(AppInfo.detailLine())
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .navigationTitle("我的")
            .alert("导出原始课表 JSON？", isPresented: $confirmDump) {
                Button("复制", role: .destructive) {
                    UIPasteboard.general.string = model.rawScheduleDump()
                    dumpResult = "已复制到剪贴板"
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(Diagnostics.privacyNote)
            }
            .alert("已复制", isPresented: Binding(
                get: { dumpResult != nil },
                set: { if !$0 { dumpResult = nil } }
            )) {
                Button("好", role: .cancel) { dumpResult = nil }
            } message: {
                Text(dumpResult ?? "")
            }
        }
    }
}
