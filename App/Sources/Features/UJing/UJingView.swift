import SwiftUI

/// U净：登录、余额与洗澡/喝水/洗衣入口。
///
/// 主页只留账号和分类入口，各业务的具体内容都在自己的页面里：
/// 洗澡 → `ShowerView`，洗衣服 → `WasherOrderView`，
/// 喝水 → `WaterTakeView`，吹头发 → `DryerOrderView`。
enum UJingDestination: Hashable {
    case water, shower, washer, dryer
}

/// 首页业务入口直接显示目标页；未登录时只显示登录表单。
struct UJingServiceView: View {
    let destination: UJingDestination
    @State private var loggedIn = UJingStore().account().loggedIn

    var body: some View {
        Group {
            if loggedIn {
                switch destination {
                case .water: WaterTakeView()
                case .shower: ShowerView()
                case .washer: WasherOrderView()
                case .dryer: DryerOrderView()
                }
            } else {
                UJingView(loginOnly: true, onAuthenticated: { loggedIn = true })
            }
        }
        .onAppear { loggedIn = UJingStore().account().loggedIn }
    }
}

struct UJingView: View {
    var loginOnly = false
    var onAuthenticated: (() -> Void)? = nil
    @State private var destination: UJingDestination? = nil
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
            if account.loggedIn && loginOnly {
                ProgressView()
            } else if account.loggedIn {
                accountSection
                categorySection
                Section {
                    Button { reloadBalance() } label: {
                        Label("刷新余额", systemImage: "arrow.clockwise")
                    }
                    .disabled(loadingData)
                    Button(role: .destructive) {
                        store.logout()
                        account = store.account()
                        clearData()
                    } label: {
                        Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
                if let balanceFailure {
                    failureSection(balanceFailure)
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
        .listSectionSpacing(16)
        .navigationTitle("U净")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $destination) { target in
            switch target {
            case .water: WaterTakeView()
            case .shower: ShowerView()
            case .washer: WasherOrderView()
                case .dryer: DryerOrderView()
            }
        }
        .refreshable { reloadBalance() }
        .task {
            account = store.account()
            if mobile.isEmpty { mobile = account.mobile }
            if account.loggedIn {
                reloadBalance()
                if loginOnly { onAuthenticated?() }
            }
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
                clearData()
                account = store.account()
                onAuthenticated?()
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
            VStack(alignment: .leading, spacing: 12) {
                Text("余额").font(.headline).foregroundStyle(.secondary)
                Text(balance?.totalText ?? "—")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        }
    }

    private var categorySection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                categoryButton("洗澡", icon: "shower.fill", target: .shower)
                categoryButton("喝水", icon: "drop.fill", target: .water)
                categoryButton("洗衣", icon: "washer.fill", target: .washer)
                categoryButton("吹风机", icon: "wind", target: .dryer)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    private func categoryButton(_ title: String, icon: String, target: UJingDestination) -> some View {
        Button {
            destination = target
        } label: {
            Color.clear
                .frame(height: 112)
                .overlay {
                    VStack(spacing: 10) {
                        Image(systemName: icon)
                            .font(.system(size: 30))
                            .frame(width: 40, height: 40)
                            .foregroundStyle(Color.accentColor)
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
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
        // 余额属于学校服务主体，登录主体可能是其他业务主体。
        let subject = UJingAPI.defaultSubjectID

        Task {
            let result = try? await UJingAPI.balance(token: token, subjectID: subject)
            await MainActor.run {
                // 丢弃退出或重新登录前发起的余额响应，不能覆盖新会话。
                guard store.account().token == token, account.token == token else { return }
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
        loadingData = false
        balance = nil
        balanceFailure = nil
        message = nil
        isError = false
    }
}
