import SwiftUI

/// U净：登录 + 四个分类入口（洗澡 / 洗衣服 / 喝水 / 吹头发）。
///
/// 主页只留账号和分类入口，各业务的具体内容都在自己的页面里：
/// 洗澡 → `ShowerView`，洗衣服 → `WasherOrderView`，
/// 喝水 → `WaterTakeView`，吹头发 → `DryerOrderView`。
struct UJingView: View {
    @State private var store = UJingStore()
    @State private var account = UJingAccount()

    @State private var mobile = ""
    @State private var captcha = ""
    @State private var working = false
    @State private var message: String?
    @State private var isError = false
    @State private var countdown = 0

    @State private var balance: UJingModels.Balance?
    @State private var balanceFailure: String?
    @State private var loadingData = false

    var body: some View {
        List {
            if account.loggedIn {
                accountSection
                categorySection
                if let balanceFailure {
                    failureSection(balanceFailure)
                }
                Section {
                    Button {
                        reloadBalance()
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
        .refreshable { reloadBalance() }
        .task {
            account = store.account()
            if mobile.isEmpty { mobile = account.mobile }
            if account.loggedIn { reloadBalance() }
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
                reloadBalance()
            } catch {
                working = false
                isError = true
                message = (error as? LocalizedError)?.errorDescription ?? "登录失败"
            }
        }
    }

    // MARK: - 已登录：账号

    private var accountSection: some View {
        Section {
            LabeledContent("余额", value: balance?.totalText ?? "—")
            if !account.nickText.isEmpty {
                LabeledContent("昵称", value: account.nickText)
            }
            LabeledContent("手机号", value: account.mobile)
            if !account.college.isEmpty {
                LabeledContent("学院", value: account.college)
            }
            LabeledContent("服务主体", value: "\(account.serviceSubjectID)")
            if let balance, balance.giftFen > 0 {
                LabeledContent("其中赠送", value: balance.giftText)
            }
            if balance == nil, balanceFailure == nil {
                Text("余额读取中…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            NavigationLink {
                RechargeView()
            } label: {
                Label("充值", systemImage: "creditcard")
            }
            if loadingData {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("读取中…").font(.footnote)
                }
            }
        } header: {
            Text("账号")
        } footer: {
            if balance == nil, balanceFailure != nil {
                Text("余额读取失败：显示「—」而不是编一个 0 元。")
            }
        }
    }

    // MARK: - 已登录：四个分类

    private var categorySection: some View {
        Section {
            NavigationLink {
                ShowerView()
            } label: {
                categoryRow("洗澡", "选澡堂、设用水码、激活/取消", "shower.fill")
            }
            NavigationLink {
                WasherOrderView()
            } label: {
                categoryRow("洗衣服", "扫机身码下单，可选洗衣液/除菌液", "washer")
            }
            NavigationLink {
                WaterTakeView()
            } label: {
                categoryRow("喝水", "扫饮水机码取水，记录在页面里", "drop.fill")
            }
            NavigationLink {
                DryerOrderView()
            } label: {
                categoryRow("吹头发", "扫吹风机码下单", "wind")
            }
        } footer: {
            Text("取水走余额（小票）支付；洗衣与吹头发下单后需支付宝付款。")
        }
    }

    private func categoryRow(_ title: String, _ detail: String, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
        }
    }

    private func failureSection(_ line: String) -> some View {
        Section("加载失败") {
            Label(line, systemImage: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(.orange)
            Button("重试") { reloadBalance() }
                .font(.footnote)
        }
    }

    // MARK: - 数据加载

    /// 主页只读余额；门店/洗浴状态由 `ShowerView` 自己读，订单在各自页面里。
    private func reloadBalance() {
        guard !loadingData, account.loggedIn else { return }
        loadingData = true
        balanceFailure = nil
        let token = account.token
        let subject = account.serviceSubjectID

        Task {
            let result = try? await UJingAPI.balance(token: token, subjectID: subject)
            await MainActor.run {
                if let result {
                    if result.ok {
                        if let value = UJingModels.balance(result) {
                            balance = value
                            store.updateAccount { account in
                                account.balanceFen = value.totalFen
                                account.balanceAt = Int64(Date().timeIntervalSince1970 * 1000)
                            }
                        } else {
                            balanceFailure = "余额：返回内容解析失败"
                        }
                    } else {
                        let detail = result.message.isEmpty ? "code \(result.code)" : result.message
                        balanceFailure = "余额：\(detail)"
                        // 余额都读不到通常是登录过期：直接说清楚，别让用户对着空白猜
                        isError = true
                        message = "余额读取失败（\(detail)），登录可能已过期：退出登录后重新登录。"
                    }
                } else {
                    balanceFailure = "余额：请求失败"
                }
                loadingData = false
            }
        }
    }

    private func clearData() {
        balance = nil
        balanceFailure = nil
        message = nil
        isError = false
    }
}
