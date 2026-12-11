import SwiftUI

/// 洗澡：澡堂选择、用水码、激活/取消，收成一个独立分类页。
///
/// 这些内容原来散在 U净 主页的「澡堂」区块和「用水码与激活」区块里，
/// 主页因此很长；现在主页只留四个分类入口，具体动作都在各自页面里。
struct ShowerView: View {
    @State private var store = UJingStore()
    @State private var account = UJingAccount()

    @State private var stores: UJingModels.ShowerStoresPage = .empty
    @State private var status = UJingModels.ShowerStatus()
    @State private var selected: UJingModels.ShowerStore?

    @State private var code8 = ""
    @State private var codeInput = ""
    @State private var hours = 2
    @State private var busy = false
    @State private var message = ""
    @State private var messageIsError = false
    @State private var confirmActivate = false

    @State private var showerSubjectID = UJingAPI.defaultSubjectID
    @State private var loading = false
    @State private var failures: [String] = []

    var body: some View {
        List {
            if !account.loggedIn {
                Section {
                    Text("需要先登录 U净。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                storeSection
                codeSection
                failureSection
            }
        }
        .navigationTitle("洗澡")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .confirmationDialog(
            "确定激活洗浴？",
            isPresented: $confirmActivate,
            titleVisibility: .visible
        ) {
            Button("激活 \(hours) 小时（扣余额）") {
                Task { await activate() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("澡堂：\(selected?.name ?? "未选择")，时长 \(hours) 小时，费用按平台规则从 U净 余额扣除。")
        }
        .task {
            account = store.account()
            if account.loggedIn { await reload() }
        }
    }

    // MARK: - 澡堂

    private var storeSection: some View {
        Section {
            LabeledContent(
                "当前状态",
                value: status.active ? "使用中 · 剩余 \(status.ttlText)" : "未激活"
            )
            if !status.storeName.isEmpty {
                LabeledContent("正在使用", value: status.storeName)
            }
            LabeledContent("已选澡堂", value: selected?.name ?? "未选择")
            if let selected {
                LabeledContent("空闲", value: ShowerStoreGrouping.freeText(selected))
            }
            NavigationLink {
                ShowerStorePickerView(
                    stores: stores.stores,
                    selectedID: selected?.id ?? stores.latestStoreID
                ) { picked in
                    selected = picked
                }
            } label: {
                Label("选择澡堂（\(stores.stores.count)）", systemImage: "building.2")
            }
            if loading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("读取中…").font(.footnote)
                }
            }
        } header: {
            Text("澡堂")
        } footer: {
            Text("选好澡堂，再用下面的用水码激活；激活按小时从余额扣费。")
        }
    }

    // MARK: - 用水码与激活

    private var codeSection: some View {
        Section {
            if !code8.isEmpty {
                LabeledContent("用水码", value: code8)
            }
            HStack {
                TextField("6 位用水码", text: $codeInput)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button(code8.isEmpty ? "设置" : "更新") {
                    Task { await setCode() }
                }
                .buttonStyle(.borderless)
                .disabled(busy || ShowerAction.validateCode(codeInput) == nil)
            }
            Stepper(
                "时长：\(hours) 小时",
                value: $hours,
                in: status.codeMinHours...max(status.codeMaxHours, status.codeMinHours)
            )

            Button {
                confirmActivate = true
            } label: {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(busy ? "处理中…" : "激活洗浴").fontWeight(.semibold)
                }
            }
            .disabled(busy || !ShowerAction.canActivate(code8: code8, storeID: selected?.id ?? ""))

            if status.active {
                Button("取消激活", role: .destructive) {
                    Task { await cancel() }
                }
                .disabled(busy)
            }

            if !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(messageIsError ? Color.red : Color.secondary)
            }
        } header: {
            Text("用水码")
        } footer: {
            Text("用水码是 6 位数字，平台只存 8 位内部码；设置成功后上面显示的是服务端返回的那个。")
        }
    }

    private var failureSection: some View {
        Group {
            if !failures.isEmpty {
                Section("加载失败") {
                    ForEach(failures, id: \.self) { line in
                        Label(line, systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Button("重试") { Task { await reload() } }
                        .font(.footnote)
                }
            }
        }
    }

    // MARK: - 动作

    private func setCode() async {
        guard let code6 = ShowerAction.validateCode(codeInput) else {
            message = "用水码必须是 6 位数字"
            messageIsError = true
            return
        }
        guard account.loggedIn else { return }
        busy = true
        messageIsError = false
        defer { busy = false }

        let api = LiveShowerAPI()
        do {
            let hasExisting = !code8.isEmpty
            var result = try await api.setCode(
                account.token, showerSubjectID, code6, update: hasExisting
            )
            // 兜底：服务端对「有没有码」的判定和我们不一致时，换另一个动作再试一次
            if !result.ok && !hasExisting {
                result = try await api.setCode(
                    account.token, showerSubjectID, code6, update: true
                )
            } else if !result.ok && hasExisting {
                result = try await api.setCode(
                    account.token, showerSubjectID, code6, update: false
                )
            }
            if result.ok {
                code8 = (result.object?["code"] as? String) ?? ""
                codeInput = ""
                message = code8.isEmpty ? "用水码已保存" : "用水码已保存：\(code8)"
            } else {
                message = result.message.isEmpty ? "设置失败（\(result.code)）" : result.message
                messageIsError = true
            }
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            messageIsError = true
        }
        if !messageIsError { await reload() }
    }

    private func activate() async {
        guard let selected, !code8.isEmpty, account.loggedIn else { return }
        busy = true
        messageIsError = false
        defer { busy = false }

        do {
            let result = try await LiveShowerAPI().activate(
                account.token, showerSubjectID, selected.id, code8, hours
            )
            let outcome = ShowerAction.describeActivate(result, hours: hours)
            message = outcome.text
            messageIsError = !outcome.ok
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            messageIsError = true
        }
        await reload()
    }

    private func cancel() async {
        guard let target = selected ?? stores.stores.first(where: { $0.name == status.storeName }),
              !code8.isEmpty, account.loggedIn else {
            message = "取消失败：缺少澡堂或用水码信息"
            messageIsError = true
            return
        }
        busy = true
        messageIsError = false
        defer { busy = false }

        do {
            let result = try await LiveShowerAPI().cancel(
                account.token, showerSubjectID, target.id, code8
            )
            message = result.ok
                ? "已取消激活"
                : (result.message.isEmpty ? "取消失败（\(result.code)）" : result.message)
            messageIsError = !result.ok
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            messageIsError = true
        }
        await reload()
    }

    // MARK: - 加载

    private func reload() async {
        guard account.loggedIn, !loading else { return }
        loading = true
        failures = []
        let token = account.token
        var subject = account.serviceSubjectID

        var storesResult = try? await UJingAPI.showerStores(token: token, subjectID: subject)
        // 上游实测登录主体可能无澡堂；仅对明确空列表尝试已验证学校主体。
        if let result = storesResult, result.ok,
           let rows = result.object?["stores"] as? [Any], rows.isEmpty,
           subject != UJingAPI.defaultSubjectID {
            subject = UJingAPI.defaultSubjectID
            storesResult = try? await UJingAPI.showerStores(token: token, subjectID: subject)
        }
        showerSubjectID = subject
        let statusResult = try? await UJingAPI.showerUserStatus(token: token, subjectID: subject)
        let codeResult = try? await UJingAPI.showerCodeGet(token: token, subjectID: subject)

        if let result = storesResult {
            if result.ok {
                if result.object?["stores"] is [Any] {
                    stores = UJingModels.showerStores(result)
                    if stores.stores.isEmpty { failures.append("澡堂：服务端未返回可用澡堂") }
                } else {
                    failures.append("澡堂：返回内容解析失败")
                }
            } else {
                failures.append("洗浴门店：\(result.message.isEmpty ? "code \(result.code)" : result.message)")
            }
        } else {
            failures.append("洗浴门店：请求失败")
        }

        if let result = statusResult {
            if result.ok {
                status = UJingModels.showerStatus(result)
                hours = min(max(hours, status.codeMinHours), max(status.codeMaxHours, status.codeMinHours))
            } else {
                failures.append("洗浴状态：\(result.message.isEmpty ? "code \(result.code)" : result.message)")
            }
        } else {
            failures.append("洗浴状态：请求失败")
        }

        if let result = codeResult, result.ok,
           let existing = result.object?["code"] as? String, !existing.isEmpty {
            code8 = existing
        }

        if selected == nil, !stores.latestStoreID.isEmpty {
            selected = stores.stores.first { $0.id == stores.latestStoreID }
        }
        loading = false
    }
}
