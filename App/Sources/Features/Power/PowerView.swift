import Charts
import SwiftUI

/// 宿舍电费：登录 → 四级选择 → 读数。
///
/// 层级 id 一律用服务端返回的 `value`，不用房间号文本 —— 上游实测，
/// 手填房间号会命中另一个 MQTT 设备，读数恒为 0。
struct PowerView: View {
    @State private var model = PowerModel()
    @State private var account: String = ""
    @State private var password: String = ""

    var body: some View {
        Group {
            if model.config.ready {
                meterView
            } else if model.config.account.isEmpty {
                loginView
            } else {
                bindingView
            }
        }
        .navigationTitle("宿舍电费")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.config.account.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if model.config.bound {
                            Button("重新绑定房间") { model.resetBinding() }
                        }
                        Button("退出并清除本机配置", role: .destructive) { model.signOut() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
    }

    // MARK: - 登录

    private var loginView: some View {
        Form {
            Section {
                TextField("学号", text: $account)
                    .textContentType(.username)
                    .keyboardType(.asciiCapable)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                SecureField("密码", text: $password)
                    .textContentType(.password)
            } header: {
                Text("缴费平台账户")
            } footer: {
                Text("账号密码只保存在本机（Keychain 保护的密钥加密），用于换取 70 天有效的会话凭证。")
            }

            if let error = model.errorText {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    Task { await model.login(account: account, password: password) }
                } label: {
                    HStack {
                        Spacer()
                        if model.isWorking { ProgressView().padding(.trailing, 6) }
                        Text(model.isWorking ? "登录中…" : "登录")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(model.isWorking || account.isEmpty || password.isEmpty)
            }
        }
    }

    // MARK: - 四级选择

    private var bindingView: some View {
        List {
            Section("选择宿舍") {
                Text("按顺序选择校区 → 楼栋 → 楼层 → 房间，选完会自动读表。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let error = model.errorText {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if model.isWorking {
                Section {
                    HStack {
                        ProgressView()
                        Text(workingText).font(.footnote)
                    }
                }
            }

            levelSection(
                "校区", nodes: model.campuses, selected: model.config.campusId
            ) { node in
                Task { await model.selectCampus(node) }
            }

            if !model.buildings.isEmpty {
                levelSection(
                    "楼栋", nodes: model.buildings, selected: model.config.buildingId
                ) { node in
                    Task { await model.selectBuilding(node) }
                }
            }

            if !model.floors.isEmpty {
                levelSection(
                    "楼层", nodes: model.floors, selected: model.config.floorId
                ) { node in
                    Task { await model.selectFloor(node) }
                }
            }

            if !model.rooms.isEmpty {
                levelSection(
                    "房间", nodes: model.rooms, selected: model.config.roomId
                ) { node in
                    Task { await model.selectRoom(node) }
                }
            }
        }
    }

    private var workingText: String {
        if case .working(let text) = model.phase { return text }
        return "处理中…"
    }

    private func levelSection(
        _ title: String,
        nodes: [PowerAPI.Node],
        selected: String,
        onTap: @escaping (PowerAPI.Node) -> Void
    ) -> some View {
        Section(title) {
            ForEach(nodes) { node in
                Button {
                    onTap(node)
                } label: {
                    HStack {
                        Text(node.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        if node.value == selected {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 读数

    private var meterView: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.config.place)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(model.config.battery)
                            .font(.system(size: 42, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text("度")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    if !model.config.deviceName.isEmpty {
                        Text(model.config.deviceName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !model.config.deviceCode.isEmpty {
                        Text(model.config.deviceCode)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 8)
            } header: {
                Text("剩余电量")
            } footer: {
                if model.config.meterAt > 0 {
                    Text("更新于 \(formatted(model.config.meterAt))")
                }
            }

            trendSection

            if let error = model.errorText {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    Task { await model.readMeter() }
                } label: {
                    HStack {
                        if model.isWorking { ProgressView().padding(.trailing, 6) }
                        Text(model.isWorking ? "读表中…" : "刷新读数")
                    }
                }
                .disabled(model.isWorking)

                if let url = PowerAPI.payURL() {
                    Link(destination: url) {
                        Label("打开缴费页（Safari）", systemImage: "safari")
                    }
                }
                if let home = PowerAPI.homeURL() {
                    Link(destination: home) {
                        Label("先登录缴费平台", systemImage: "person.badge.key")
                    }
                    .font(.footnote)
                }
            } footer: {
                // 缴费页是平台自己的 H5 应用，鉴权靠它自己的登录态（localStorage/cookie），
                // 本 App 的 token 传不过去 —— 所以第一次点「缴费页」会看到「请求未授权」。
                // 这不是本 App 的 bug：上游 Android 也只是打开同一个网页，没有做网页支付。
                Text("缴费页需要用缴费平台自己的账号登录一次（Safari 会记住登录态）。第一次打开若显示「请求未授权」，请先用下面的「先登录缴费平台」登录，再回到缴费页。")
                    .font(.caption2)
            }

            Section {
                LabeledContent("账户", value: model.config.account)
                LabeledContent("校区", value: model.config.campusName)
                LabeledContent("位置", value: model.config.place)
            }
        }
    }

    // MARK: - 每日用电

    /// 学校接口只给「此刻余额」，没有按天的账单。
    /// 所以这张图是本机每次读表攒出来的：相邻两条读数相减 = 这段时间用了多少。
    /// 数据不足时明确说「攒够两天」，不画假曲线。
    @ViewBuilder
    private var trendSection: some View {
        Section {
            if model.dailyUsage.isEmpty {
                Text("平台只给「此刻余额」，没有每日账单。本机每次刷新记一条读数，攒够两天就能算出每天用了多少度。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Chart(Array(model.dailyUsage.suffix(14))) { item in
                    BarMark(
                        x: .value("日期", Date(timeIntervalSince1970: Double(item.dayStart) / 1000)),
                        y: .value("用电", item.kwh)
                    )
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(2)
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .frame(height: 150)
                .padding(.vertical, 4)

                if let average = model.averageDaily {
                    LabeledContent("近 7 天日均", value: "\(PowerTrend.kwhText(average)) 度/天")
                }
                if let left = model.estimatedDaysLeft {
                    LabeledContent("按这个速度还能用", value: "\(PowerTrend.daysText(left)) 天")
                }
                LabeledContent(
                    "记录以来合计",
                    value: "\(PowerTrend.kwhText(PowerTrend.total(model.dailyUsage))) 度"
                )
            }
        } header: {
            Text("每日用电")
        } footer: {
            if model.history.isEmpty {
                Text("还没有读数记录。点下面的「刷新读数」记下第一条。")
            } else {
                Text("共 \(model.history.count) 条读数，最多保留 30 天。余额往上跳的那天算充值，不计入用电。")
            }
        }
    }

    private func formatted(_ millis: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

#Preview {
    NavigationStack { PowerView() }
}
