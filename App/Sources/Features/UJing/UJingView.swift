import SwiftUI

/// U净：登录 + 账号信息 + 只读查询。
///
/// ⚠️ 这一块**未在真机验证**：登录需要短信验证码，我无法代收短信。
/// 界面里明确标出这一点，下单/激活这类花钱操作故意没有做。
struct UJingView: View {
    @State private var store = UJingStore()
    @State private var account = UJingAccount()

    @State private var mobile = ""
    @State private var captcha = ""
    @State private var working = false
    @State private var message: String?
    @State private var isError = false
    @State private var countdown = 0

    var body: some View {
        List {
            Section {
                Label(
                    "未在真机验证：登录需要短信验证码，当前只实现了登录与只读查询",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
            }

            if account.loggedIn {
                accountSection
                readOnlySection
                Section {
                    Button(role: .destructive) {
                        store.logout()
                        account = store.account()
                        message = nil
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
        .task {
            account = store.account()
            if mobile.isEmpty { mobile = account.mobile }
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
            Text("验证码会发到你填的这个手机号。注意：我没有真机可验证，登录成功与否取决于服务端是否仍接受这套参数。")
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
                    account.userID = Int64((payload["userId"] as? NSNumber)?.int64Value ?? 0)
                    account.serviceSubjectID =
                        (payload["serviceSubjectId"] as? NSNumber)?.intValue
                        ?? UJingAPI.defaultSubjectID
                    account.loginAt = Int64(Date().timeIntervalSince1970 * 1000)
                }
                account = store.account()
                captcha = ""
                isError = false
                message = "登录成功"
            } catch {
                working = false
                isError = true
                message = (error as? LocalizedError)?.errorDescription ?? "登录失败"
            }
        }
    }

    // MARK: - 已登录

    private var accountSection: some View {
        Section("账号") {
            LabeledContent("昵称", value: account.nick.isEmpty ? "—" : account.nick)
            LabeledContent("手机号", value: account.mobile)
            if !account.college.isEmpty {
                LabeledContent("学院", value: account.college)
            }
            LabeledContent("余额", value: account.balanceText)
            if account.balanceFen < 0 {
                Text("余额接口未实现：上游要带 serviceSubjectId，且属于消费类操作，暂不拉取。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var readOnlySection: some View {
        Section("只读查询") {
            LabeledContent("服务主体", value: "\(account.serviceSubjectID)")
            Text("饮水取水码、洗浴门店状态等接口已移植，但需要真实账号才能验证返回结构；当前版本先不展示，避免显示「看起来对」的假数据。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
