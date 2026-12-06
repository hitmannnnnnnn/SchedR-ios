import SwiftUI

/// U净：登录 + 已用真实账号验证过的只读数据。
///
/// 验证范围（2026-12-05 实测）：发送验证码、登录、洗浴门店、洗浴状态、
/// 饮水取水码、饮水订单列表。**下单/激活/取消没有做**——会花钱，且无法验证结果。
struct UJingView: View {
    @State private var store = UJingStore()
    @State private var account = UJingAccount()

    @State private var mobile = ""
    @State private var captcha = ""
    @State private var working = false
    @State private var message: String?
    @State private var isError = false
    @State private var countdown = 0

    @State private var stores: UJingModels.ShowerStoresPage = .empty
    @State private var showerStatus = UJingModels.ShowerStatus()
    @State private var fixCode = UJingModels.WaterFixCode()
    @State private var orders: [UJingModels.WaterOrder] = []
    @State private var washerOrders: [UJingModels.WasherOrder] = []
    @State private var balance: UJingModels.Balance?
    @State private var loadingData = false
    /// 每个接口各自的失败原因（为空表示都成功）
    @State private var loadFailures: [String] = []
    // 洗浴：选中的浴室、8 位用水码、输入框、时长、忙状态与提示
    @State private var selectedShowerStore: UJingModels.ShowerStore?
    @State private var showerCode8: String = ""
    @State private var showerCodeInput: String = ""
    @State private var showerHours: Int = 2
    @State private var showerBusy = false
    @State private var showerMessage = ""
    @State private var showerMessageIsError = false
    @State private var confirmActivateShower = false

    var body: some View {
        List {
            if account.loggedIn {
                accountSection
                actionSection
                failureSection
                showerSection
                washerSection
                waterSection
                orderSection
                Section {
                    Button {
                        reloadAll()
                    } label: {
                        Label("刷新数据", systemImage: "arrow.clockwise")
                    }
                    .disabled(loadingData)

                    Button(role: .destructive) {
                        store.logout()
                        account = store.account()
                        clearData()
                    } label: {
                        Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } footer: {
                    Text("退出只清 token 与余额，手机号会保留。")
                }
            } else {
                loginSection
            }

            if let message {
                Section {
                    Label(
                        message,
                        systemImage: isError ? "exclamationmark.triangle" : "info.circle"
                    )
                    .font(.footnote)
                    .foregroundStyle(isError ? Color.red : Color.secondary)
                }
            }

        }
        .navigationTitle("U净")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "确定激活洗浴？",
            isPresented: $confirmActivateShower,
            titleVisibility: .visible
        ) {
            Button("激活 \(showerHours) 小时（扣余额）") {
                Task { await activateShower() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("浴室：\(selectedShowerStore?.name ?? "未选择")，时长 \(showerHours) 小时，费用按平台规则从 U净 余额扣除。")
        }
        .task {
            account = store.account()
            if mobile.isEmpty { mobile = account.mobile }
            if account.loggedIn { reloadAll() }
        }
    }

    // MARK: - 登录

    /// ★ 只有 `body` 自动带 `@ViewBuilder`；这个计算属性返回两个 Section，
    ///   必须显式标注，否则报 "opaque return type ... no return statements"。
    @ViewBuilder
    private var loginSection: some View {
        Section {
            TextField("手机号", text: $mobile)
                .keyboardType(.numberPad)
                .textContentType(.telephoneNumber)
            HStack {
                TextField("短信验证码", text: $captcha)
                    .keyboardType(.numberPad)
                Button(countdown > 0 ? "\(countdown)s" : "获取验证码") {
                    sendCaptcha()
                }
                .disabled(working || countdown > 0 || mobile.count < 6)
            }
        } header: {
            Text("登录")
        } footer: {
            Text("验证码发到上面填的手机号。发送与登录接口已用真实账号验证通过。")
        }

        Section {
            Button {
                login()
            } label: {
                HStack {
                    Spacer()
                    if working { ProgressView().padding(.trailing, 6) }
                    Text(working ? "登录中…" : "登录")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(working || mobile.count < 6 || captcha.isEmpty)
        }
    }

    private func sendCaptcha() {
        guard countdown == 0 else { return }
        working = true
        message = nil
        let number = mobile.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                let result = try await UJingAPI.sendCaptcha(mobile: number)
                working = false
                if result.ok {
                    isError = false
                    message = "验证码已发送"
                    startCountdown()
                } else {
                    isError = true
                    message = result.message.isEmpty ? "发送失败（code \(result.code)）" : result.message
                }
            } catch {
                working = false
                isError = true
                message = (error as? LocalizedError)?.errorDescription ?? "发送失败"
            }
        }
    }

    private func startCountdown() {
        countdown = 60
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            Task { @MainActor in
                if countdown <= 1 {
                    countdown = 0
                    timer.invalidate()
                } else {
                    countdown -= 1
                }
            }
        }
    }

    private func login() {
        working = true
        message = nil
        let number = mobile.trimmingCharacters(in: .whitespaces)
        let code = captcha.trimmingCharacters(in: .whitespaces)

        Task {
            do {
                let result = try await UJingAPI.login(mobile: number, captcha: code)
                working = false
                guard result.ok, let payload = result.object else {
                    isError = true
                    message = result.message.isEmpty ? "登录失败（code \(result.code)）" : result.message
                    return
                }
                let token = (payload["token"] as? String) ?? ""
                guard !token.isEmpty else {
                    isError = true
                    message = "服务端没有返回 token"
                    return
                }
                store.updateAccount { account in
                    account.token = token
                    account.mobile = number
                    account.nick = (payload["nickName"] as? String) ?? ""
                    account.college = (payload["college"] as? String) ?? ""
                    account.userID = (payload["userId"] as? NSNumber)?.int64Value ?? 0
                    account.serviceSubjectID =
                        (payload["serviceSubjectId"] as? NSNumber)?.intValue
                        ?? UJingAPI.defaultSubjectID
                    account.loginAt = Int64(Date().timeIntervalSince1970 * 1000)
                }
                account = store.account()
                captcha = ""
                isError = false
                message = "登录成功"
                reloadAll()
            } catch {
                working = false
                isError = true
                message = (error as? LocalizedError)?.errorDescription ?? "登录失败"
            }
        }
    }

    // MARK: - 已登录的数据

    private var accountSection: some View {
        Section("账号") {
            LabeledContent("昵称", value: account.nick.isEmpty ? "—" : account.nick)
            LabeledContent("手机号", value: account.mobile)
            if !account.college.isEmpty {
                LabeledContent("学院", value: account.college)
            }
            LabeledContent("服务主体", value: "\(account.serviceSubjectID)")
            LabeledContent("余额", value: balance?.totalText ?? "—")
            if let balance, balance.giftFen > 0 {
                LabeledContent("其中赠送", value: balance.giftText)
            }
            if balance == nil {
                Text("余额读取失败：显示「—」而不是编一个 0 元。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if loadingData {
                HStack {
                    ProgressView()
                    Text("读取中…").font(.footnote)
                }
            }
        }
    }

    /// 部分/全部请求失败时，逐条列出是哪一项失败、为什么
    /// 常用操作：把「能真的做事」的入口集中到最上面，
    /// 下面各分组只放该业务的详情（门店、订单），避免整页看起来都是摆设。
    private var actionSection: some View {
        Section {
            NavigationLink {
                WaterTakeView()
            } label: {
                Label("取水（付费）", systemImage: "drop.fill")
            }
            NavigationLink {
                WasherOrderView()
            } label: {
                Label("洗衣下单（付费）", systemImage: "washer")
            }
            NavigationLink {
                DryerOrderView()
            } label: {
                Label("吹风机（付费）", systemImage: "wind")
            }
        } header: {
            Text("常用操作")
        } footer: {
            Text("取水与洗衣走余额（小票）支付；吹风机下单可做，支付需支付宝（iOS 受限）。洗浴激活在下面的「用水码与激活」。")
        }
    }

    @ViewBuilder
    private var failureSection: some View {
        if !loadFailures.isEmpty {
            Section("加载失败") {
                ForEach(loadFailures, id: \.self) { line in
                    Label(line, systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Button("重试") { reloadAll() }
                    .font(.footnote)
            }
        }
    }

    @ViewBuilder
    private var showerSection: some View {
        Section {
            if !stores.stores.isEmpty {
                ForEach(stores.stores.prefix(6)) { shower in
                    Button {
                        selectedShowerStore = shower
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(shower.name).font(.subheadline)
                                    if shower.id == stores.latestStoreID {
                                        Text("最近")
                                            .font(.system(size: 9))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(.quaternary, in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                    if selectedShowerStore?.id == shower.id {
                                        Text("已选")
                                            .font(.system(size: 9))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                if !shower.openText.isEmpty {
                                    Text(shower.openText)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text("空闲 \(shower.free)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(shower.free > 0 ? Color.green : Color.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("洗浴门店（\(stores.stores.count)）")
        } footer: {
            Text("点一行选中浴室，再用下面的用水码激活。激活会按小时从余额扣费。")
        }

        Section("用水码与激活") {
            LabeledContent(
                "当前状态",
                value: showerStatus.active
                    ? "使用中 · 剩余 \(showerStatus.ttlText)"
                    : "未激活"
            )
            if !showerStatus.storeName.isEmpty {
                LabeledContent("正在使用", value: showerStatus.storeName)
            }
            LabeledContent(
                "已选浴室",
                value: selectedShowerStore?.name ?? "未选择"
            )
            if !showerCode8.isEmpty {
                LabeledContent("用水码", value: showerCode8)
            }
            HStack {
                TextField("6 位用水码", text: $showerCodeInput)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button(showerCode8.isEmpty ? "设置" : "更新") {
                    Task { await setShowerCode() }
                }
                .buttonStyle(.borderless)
                .disabled(showerBusy || ShowerAction.validateCode(showerCodeInput) == nil)
            }
            Stepper("时长：\(showerHours) 小时", value: $showerHours,
                    in: showerStatus.codeMinHours...max(showerStatus.codeMaxHours, showerStatus.codeMinHours))

            Button {
                confirmActivateShower = true
            } label: {
                HStack {
                    if showerBusy { ProgressView().controlSize(.small) }
                    Text(showerBusy ? "处理中…" : "激活洗浴")
                        .fontWeight(.semibold)
                }
            }
            .disabled(showerBusy || !ShowerAction.canActivate(
                code8: showerCode8, storeID: selectedShowerStore?.id ?? ""
            ))

            if showerStatus.active {
                Button("取消激活", role: .destructive) {
                    Task { await cancelShower() }
                }
                .disabled(showerBusy)
            }

            if !showerMessage.isEmpty {
                Text(showerMessage)
                    .font(.caption)
                    .foregroundStyle(showerMessageIsError ? .red : .secondary)
            }
        }
    }

    @ViewBuilder
    private var washerSection: some View {
        if !washerOrders.isEmpty {
            Section("最近的洗衣订单") {
                ForEach(washerOrders.prefix(5)) { order in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(order.deviceTypeName.isEmpty ? "洗衣机" : order.deviceTypeName)
                                .font(.subheadline)
                            Text(order.deviceText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(order.statusText)
                                .font(.caption2)
                                .foregroundStyle(order.finished ? Color.secondary : Color.orange)
                            Text(order.createAt.prefix(10))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder
    private var waterSection: some View {
        Section("饮水") {
            LabeledContent("取水码", value: fixCode.displayCode)
            LabeledContent("状态", value: fixCode.enabled ? "启用" : "已停用")
        }
    }

    @ViewBuilder
    private var orderSection: some View {
        if !orders.isEmpty {
            Section("最近的饮水订单") {
                ForEach(orders) { order in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(order.storeName).font(.subheadline)
                            Text("\(order.createAt) · \(order.payModeName)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(order.priceText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - 洗浴动作

    private func setShowerCode() async {
        guard let code6 = ShowerAction.validateCode(showerCodeInput) else {
            showerMessage = "用水码必须是 6 位数字"
            showerMessageIsError = true
            return
        }
        guard account.loggedIn else { return }
        showerBusy = true
        showerMessageIsError = false
        defer { showerBusy = false }

        let api = LiveShowerAPI()
        do {
            let result = try await api.setCode(
                account.token, account.serviceSubjectID, code6, update: !showerCode8.isEmpty
            )
            if result.ok {
                let data = result.object
                showerCode8 = (data?["code"] as? String) ?? ""
                showerCodeInput = ""
                showerMessage = showerCode8.isEmpty ? "用水码已保存" : "用水码已保存：\(showerCode8)"
            } else {
                showerMessage = result.message.isEmpty ? "设置失败（\(result.code)）" : result.message
                showerMessageIsError = true
            }
        } catch {
            showerMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showerMessageIsError = true
        }
        if !showerMessageIsError { reloadAll() }
    }

    private func activateShower() async {
        guard let store = selectedShowerStore, !showerCode8.isEmpty, account.loggedIn else {
            return
        }
        showerBusy = true
        showerMessageIsError = false
        defer { showerBusy = false }

        do {
            let result = try await LiveShowerAPI().activate(
                account.token, account.serviceSubjectID, store.id, showerCode8, showerHours
            )
            let outcome = ShowerAction.describeActivate(result, hours: showerHours)
            showerMessage = outcome.text
            showerMessageIsError = !outcome.ok
        } catch {
            showerMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showerMessageIsError = true
        }
        reloadAll()
    }

    private func cancelShower() async {
        guard let store = selectedShowerStore ?? stores.stores.first(where: { $0.name == showerStatus.storeName }),
              !showerCode8.isEmpty, account.loggedIn else {
            showerMessage = "取消失败：缺少浴室或用水码信息"
            showerMessageIsError = true
            return
        }
        showerBusy = true
        showerMessageIsError = false
        defer { showerBusy = false }

        do {
            let result = try await LiveShowerAPI().cancel(
                account.token, account.serviceSubjectID, store.id, showerCode8
            )
            showerMessage = result.ok ? "已取消激活" : (result.message.isEmpty ? "取消失败（\(result.code)）" : result.message)
            showerMessageIsError = !result.ok
        } catch {
            showerMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            showerMessageIsError = true
        }
        reloadAll()
    }

    // MARK: - 数据加载

    /// 一次请求的结果：成功给值，失败给一句人话。
    private struct Loaded<T> {
        var value: T?
        var failure: String?
    }

    /// 统一处理「抛异常」与「业务码非 0」两种失败。
    ///
    /// 之前这里五个请求全用 `try?` 吞掉，业务码失败（比如登录过期返回 401）
    /// 也不会抛错 —— 结果就是用户看到一片空白，没有任何提示。
    private func load<T>(
        _ label: String,
        _ operation: () async throws -> UJingAPI.UJingResult,
        parse: (UJingAPI.UJingResult) -> T
    ) async -> Loaded<T> {
        do {
            let result = try await operation()
            guard result.ok else {
                let detail = result.message.isEmpty ? "code \(result.code)" : result.message
                return Loaded(value: nil, failure: "\(label)：\(detail)")
            }
            return Loaded(value: parse(result), failure: nil)
        } catch {
            let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return Loaded(value: nil, failure: "\(label)：\(detail)")
        }
    }

    private func reloadAll() {
        guard !loadingData, account.loggedIn else { return }
        loadingData = true
        loadFailures = []
        let token = account.token
        let subject = account.serviceSubjectID

        Task {
            // 顺序取只读接口：都是毫秒级，换并发不值得多担一份并发错误的类型麻烦
            let storesLoad = await load("洗浴门店") {
                try await UJingAPI.showerStores(token: token, subjectID: subject)
            } parse: { UJingModels.showerStores($0) }

            let statusLoad = await load("洗浴状态") {
                try await UJingAPI.showerUserStatus(token: token, subjectID: subject)
            } parse: { UJingModels.showerStatus($0) }

            let codeLoad = await load("取水码") {
                try await UJingAPI.waterFixCode(token: token, subjectID: subject)
            } parse: { UJingModels.waterFixCode($0) }

            let ordersLoad = await load("饮水订单") {
                try await UJingAPI.waterOrderList(token: token, limit: 5)
            } parse: { UJingModels.waterOrders($0) }

            let washerLoad = await load("洗衣订单") {
                try await UJingAPI.washerHistory(token: token)
            } parse: { UJingModels.washerOrders($0) }

            let balanceLoad = await load("余额") {
                try await UJingAPI.balance(token: token, subjectID: subject)
            } parse: { UJingModels.balance($0) }

            await MainActor.run {
                if let value = storesLoad.value { stores = value }
                if let value = statusLoad.value { showerStatus = value }
                if let value = codeLoad.value { fixCode = value }
                if let value = ordersLoad.value { orders = value }
                if let value = washerLoad.value { washerOrders = value }
                // balance 的解析器本身返回可选（解析失败时 nil），所以这里是双层可选
                if let maybeBalance = balanceLoad.value, let value = maybeBalance {
                    balance = value
                    store.updateAccount { account in
                        account.balanceFen = value.totalFen
                        account.balanceAt = Int64(Date().timeIntervalSince1970 * 1000)
                    }
                }

                // 六个 Loaded<T> 是不同的泛型，不能放进同一个数组；
                // 逐个取 failure（都是 String?）再压平
                loadFailures = [
                    storesLoad.failure, statusLoad.failure, codeLoad.failure,
                    ordersLoad.failure, washerLoad.failure, balanceLoad.failure,
                ].compactMap { $0 }

                // 全部失败通常是登录过期：直接提示重新登录，而不是让用户对着空页面猜
                if loadFailures.count == 6 {
                    isError = true
                    message = "所有请求都失败了，登录可能已过期：请退出登录后重新登录。"
                }
                loadingData = false
            }
        }
    }

    private func clearData() {
        stores = .empty
        showerStatus = UJingModels.ShowerStatus()
        fixCode = UJingModels.WaterFixCode()
        orders = []
        washerOrders = []
        balance = nil
        message = nil
    }
}
