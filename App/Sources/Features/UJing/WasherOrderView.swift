import SwiftUI
import VisionKit

/// 洗衣下单：扫码 → 选套餐（可加购）→ 下单 → 支付宝支付。
///
/// 洗衣机在平台上只支持支付宝支付，所以这里**没有**小票余额这条路：
/// 下单后直接取支付宝支付参数，用 alipays:// 唤起收银台，
/// 再用 lastPayStatus 轮询确认结果。
struct WasherOrderView: View {
    @Environment(AppModel.self) private var model
    @StateObject private var state = WasherOrderState()
    @Environment(\.scenePhase) private var scenePhase
    @State private var namingID: String?
    @State private var showNaming = false
    @State private var namingText = ""

    var body: some View {
        Form {
            Section {
                Button {
                    state.showScanner = true
                } label: {
                    HStack {
                        if state.busy { ProgressView().controlSize(.small) }
                        Label(state.busy ? state.stepText : "扫码洗衣服", systemImage: "qrcode.viewfinder")
                            .fontWeight(.semibold)
                    }
                }
                .disabled(state.busy || !state.orderID.isEmpty)
            } header: {
                Text("设备")
            } footer: {
                Text("扫洗衣机机身上的二维码，识别成功后会直接列出套餐。")
            }

            if !state.favorites.isEmpty {
                Section("常用洗衣机") {
                    ForEach(state.favorites) { washer in
                        Button(washer.displayName) {
                            state.qrText = washer.qr
                            Task { await state.scan() }
                        }.disabled(state.busy || !state.orderID.isEmpty)
                        .swipeActions(allowsFullSwipe: false) {
                            Button("删除", role: .destructive) { state.removeFavorite(washer.id) }
                            Button("重命名") {
                                namingText = washer.displayName
                                namingID = washer.id
                                showNaming = true
                            }.tint(.blue)
                        }
                    }
                }
            }
            if !state.orderID.isEmpty {
                Section("当前订单") {
                    if let order = state.currentOrder {
                        Text(order.deviceText)
                        LabeledContent("状态", value: order.statusText)
                        if order.remainTime > 0 {
                            LabeledContent("剩余时间", value: "\(order.remainTime / 60) 分钟")
                        }
                    } else {
                        Text("订单状态待刷新").foregroundStyle(.secondary)
                    }
                    if state.selected != nil {
                        Text("下单选择：\(state.summaryText)").font(.subheadline)
                    }
                    LabeledContent("支付", value: state.paymentConfirmed ? "已确认" : "待确认")
                    Button("刷新订单状态") { Task { await state.refreshCurrentOrder() } }
                        .disabled(state.busy)
                    if !state.paymentConfirmed && !state.orderClosed {
                        Button("重新获取支付宝支付") {
                            Task { await state.retryPayment() }
                        }.disabled(state.busy)
                    }
                    if state.currentOrder.map({ ["50", "51", "53"].contains($0.status) }) == true {
                        Button("完成并选择洗衣机") { state.finishOrder() }
                    }
                }
            }

            if let device = state.device, state.orderID.isEmpty {
                Section {
                    LabeledContent("状态", value: device.orderEnabled ? "可下单" : (device.reason.isEmpty ? "不可用" : device.reason))
                } header: {
                    Text("识别结果")
                }
            }

            if !state.programs.isEmpty && state.orderID.isEmpty {
                Section {
                    ForEach(state.programs) { program in
                        Button {
                            state.selected = program
                            state.addonSelection = [:]   // 默认不加购
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(program.name).font(.subheadline)
                                    HStack(spacing: 8) {
                                        if program.minutes > 0 {
                                            Text("\(program.minutes) 分钟")
                                        }
                                        if !program.desc.isEmpty {
                                            Text(program.desc).lineLimit(1)
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(program.priceText)
                                    .font(.caption.monospacedDigit())
                                if state.selected?.id == program.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("套餐（\(state.programs.count)）")
                } footer: {
                    Text("选中后点下面的按钮下单；下单成功再支付。")
                }

                if let program = state.selected, !program.addons.isEmpty {
                    Section {
                        ForEach(program.addons) { feature in
                            let isOn = state.addonSelection[feature.key] != nil
                            Toggle(feature.name, isOn: Binding(
                                get: { isOn },
                                set: { on in
                                    if on {
                                        state.addonSelection[feature.key] =
                                            feature.defaultPaidOption?.id
                                    } else {
                                        state.addonSelection.removeValue(forKey: feature.key)
                                    }
                                }
                            ))

                            // 勾选后若有多档，允许换成别的档
                            if isOn, feature.paidOptions.count > 1 {
                                Picker("规格", selection: Binding(
                                    get: { state.addonSelection[feature.key] ?? feature.defaultPaidOption?.id ?? 0 },
                                    set: { state.addonSelection[feature.key] = $0 }
                                )) {
                                    ForEach(feature.paidOptions) { option in
                                        Text("\(option.name)（\(option.priceText)）").tag(option.id)
                                    }
                                }
                                .pickerStyle(.menu)
                            }

                            if !feature.tip.isEmpty {
                                Text(feature.tip)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("加购（可选）")
                    } footer: {
                        let extra = WasherAddons.totalFen(program.addons, selections: state.addonSelection)
                        Text(extra > 0
                             ? String(format: "加购 %@，本次合计 %@。",
                                      String(format: "%.2f 元", Double(extra) / 100),
                                      String(format: "%.2f 元", Double(state.totalFen) / 100))
                             : "默认不加购；勾选后会加进本次订单。")
                    }
                }

            }
            if !state.paymentConfirmed && !state.orderClosed && (!state.orderID.isEmpty || !state.programs.isEmpty) {
                Section {
                    if state.orderID.isEmpty {
                    Button {
                        state.confirmOrder = true
                    } label: {
                        HStack {
                            Spacer()
                            Text(state.orderID.isEmpty
                                 ? "下单（\(state.totalText)）"
                                 : "已下单：\(state.orderID)")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(state.busy || !state.orderID.isEmpty || state.selected == nil || !(state.device?.orderEnabled ?? false))
                    }

                    if !state.orderID.isEmpty && state.channels.isEmpty {
                        Button("重试读取支付渠道") {
                            Task {
                                await state.retryPayment()
                            }
                        }.disabled(state.busy)
                    }

                    if !state.channels.isEmpty {
                        ForEach(state.channels) { channel in
                            Button {
                                Task { await state.retryPayment(preferred: channel.channel) }
                            } label: {
                                Label("用\(channel.name)支付", systemImage: "creditcard")
                            }
                            .disabled(state.busy)
                        }
                    }

                    if state.alipayURL != nil {
                        Button {
                            state.waitingForPaymentReturn = true
                            AlipayLauncher.openRotating(state.alipayTargets, attempt: &state.attempt) { n, total, ok in
                                if ok {
                                    state.message = "已用第 \(n)/\(total) 种参数形态拉起支付宝。若仍白屏，返回后再点一次换下一种。"
                                } else {
                                    state.message = "打不开支付宝。可能没安装，或系统拦了这个跳转。"
                                    state.failed = true
                                }
                            }
                        } label: {
                            HStack {
                                if state.busy { ProgressView().controlSize(.small) }
                                Label(state.busy ? state.stepText : "用支付宝支付",
                                      systemImage: "arrow.up.right.square")
                                    .fontWeight(.semibold)
                            }
                        }
                        .disabled(state.busy)
                    }
                } header: {
                    Text("下单与支付")
                } footer: {
                    Text("创建订单不代表支付完成，付款结果以服务端查询为准。")
                }

            }

            Section {
                NavigationLink("最近的洗衣订单") {
                    WasherHistoryView(state: state)
                }
            }

            if !state.message.isEmpty {
                Section {
                    Text(state.message)
                        .font(.footnote)
                        .foregroundStyle(state.failed ? .red : .secondary)
                }
            }
        }
        .navigationTitle("洗衣下单")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            state.bind()
            await state.refreshCurrentOrder()
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
            if scenePhase == .active && !state.orderID.isEmpty {
                Task { await state.refreshCurrentOrder(invalidatePaymentLinks: false) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && state.waitingForPaymentReturn {
                state.waitingForPaymentReturn = false
                Task { await state.refreshCurrentOrder() }
            }
        }
        .alert("洗衣机名称", isPresented: $showNaming) {
            TextField("名称", text: $namingText)
            Button("保存") {
                if let id = namingID { state.renameFavorite(id, name: namingText) }
                namingID = nil
            }
            Button("取消", role: .cancel) { namingID = nil }
        }
        .confirmationDialog(
            "确定下单？",
            isPresented: $state.confirmOrder,
            titleVisibility: .visible
        ) {
            Button("下单（\(state.totalText)）") {
                Task { await state.createOrder() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("\(state.summaryText)。创建订单后读取官方支付信息，付款需你确认。")
        }
        .sheet(isPresented: $state.showScanner) {
            ScannerView { code in
                state.showScanner = false
                state.qrText = code
                Task { await state.scan() }
            }

        }
    }
}

/// 洗衣下单页的状态与动作。
@MainActor
final class WasherOrderState: ObservableObject {
    @Published var qrText = ""
    @Published var device: WasherOrder.Device?
    @Published var programs: [WasherOrder.Program] = []
    @Published var selected: WasherOrder.Program?
    /// feature.key → 选中的 optionId
    @Published var addonSelection: [String: Int] = [:]

    /// 加购合计（分）
    var addonFen: Int {
        guard let program = selected else { return 0 }
        return WasherAddons.totalFen(program.addons, selections: addonSelection)
    }

    /// 本次预计支付（分）：套餐 + 加购
    var totalFen: Int {
        (selected?.priceFen ?? 0) + addonFen
    }

    /// 「5.00 元」
    var totalText: String {
        String(format: "%.2f 元", Double(totalFen) / 100)
    }

    /// 「超强洗 + 洗衣液 + 除菌液 · 合计 5.00 元」
    var summaryText: String {
        guard let program = selected else { return "未选择套餐" }
        let names = [program.name] + program.addons.compactMap { feature -> String? in
            guard let id = addonSelection[feature.key],
                  let option = feature.options.first(where: { $0.id == id }) else { return nil }
            return feature.name
        }
        let total = String(format: "%.2f 元", Double(totalFen) / 100)
        return names.joined(separator: " + ") + " · 合计 " + total
    }
    @Published var favorites: [SavedWasher] = []
    @Published var currentOrder: UJingModels.WasherOrder?
    @Published var paymentConfirmed = false
    var orderClosed: Bool { currentOrder.map { ["50", "51", "53"].contains($0.status) } ?? false }
    var waitingForPaymentReturn = false
    private let savedStore = WasherSavedStore()
    private var saved = WasherSavedState()
    @Published var orderID = ""
    /// 可拉起支付宝的地址（拿到 orderInfo 时生成）
    @Published var alipayURL: URL?
    /// 支付宝候选地址（不同版本收银台接受的编码形态不同，逐个试）
    @Published var alipayTargets: [URL] = []
    /// 支付参数原文（仅用于支付失败时反馈，不主动显示）
    @Published var payRaw = ""
    /// 轮换尝试的下一个候选下标
    @Published var attempt = 0
    /// 最近的洗衣订单（从 U净 主页搬过来）
    @Published var history: [UJingModels.WasherOrder] = []
    /// 这一单可用的支付渠道（服务端给不出就退回已知候选）
    @Published var channels: [WasherOrder.PayChannel] = []
    @Published var copiedPay = false
    @Published var busy = false
    @Published var stepText = ""
    @Published var message = ""
    @Published var failed = false
    @Published var confirmOrder = false
    @Published var showScanner = false
    @Published var account: UJingAccount?

    private let store = UJingStore()

    /// 拉最近洗衣订单
    func loadHistory() async {
        guard let account, account.loggedIn else { return }
        if let result = try? await UJingAPI.washerHistory(token: account.token) {
            history = UJingModels.washerOrders(result)
        }
    }

    func bind() {
        account = store.account()
        guard let account else { return }
        saved = savedStore.load(account: account)
        favorites = saved.favorites
        if let draft = saved.draft {
            orderID = draft.orderID
            qrText = draft.qr
            device = draft.device
            selected = draft.program
            addonSelection = draft.addons
        }
    }

    private func save() {
        guard let account else { return }
        saved.favorites = favorites
        if !savedStore.save(saved, account: account) {
            message = "本机洗衣记录保存失败，请勿重复下单。"
            failed = true
        }
    }
    func renameFavorite(_ id: String, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = favorites.firstIndex(where: { $0.id == id }) else { return }
        favorites[index].customName = name
        save()
    }
    func removeFavorite(_ id: String) {
        favorites.removeAll { $0.id == id }
        save()
    }
    func openHistoryOrder(_ order: UJingModels.WasherOrder) -> Bool {
        guard !busy, orderID.isEmpty || orderID == String(order.id) else {
            message = "请先查看或完成当前订单。"
            return false
        }
        orderID = String(order.id)
        currentOrder = order
        device = nil
        selected = nil
        programs = []
        addonSelection = [:]
        channels = []
        alipayURL = nil
        alipayTargets = []
        paymentConfirmed = false
        saved.draft = WasherDraft(orderID: orderID, qr: "", device: nil, program: nil, addons: [:])
        save()
        return true
    }
    func finishOrder() {
        orderID = ""
        currentOrder = nil
        paymentConfirmed = false
        saved.draft = nil
        selected = nil
        programs = []
        channels = []
        alipayURL = nil
        alipayTargets = []
        save()
    }
    func refreshCurrentOrder(invalidatePaymentLinks: Bool = true) async {
        guard let account, !busy else { return }
        busy = true
        failed = false
        if invalidatePaymentLinks { alipayURL = nil; alipayTargets = [] }
        defer { busy = false }
        do {
            let result = try await UJingAPI.washerHistory(token: account.token)
            guard result.ok, result.array != nil else {
                throw UJingAPIErrorForWasher.message("订单查询失败（code \(result.code)）：\(result.message)")
            }
            history = UJingModels.washerOrders(result)
            currentOrder = history.first { String($0.id) == orderID }
            if let order = currentOrder, let device = saved.draft?.device, !order.deviceText.isEmpty {
                if let index = favorites.firstIndex(where: { $0.id == device.deviceID }) {
                    favorites[index].name = order.deviceText
                    save()
                }
            }
            if !orderID.isEmpty {
                let status = try await UJingAPI.lastPayStatus(token: account.token, orderID: orderID)
                guard status.ok, status.object?["status"] != nil else {
                    throw UJingAPIErrorForWasher.message("支付状态查询失败（code \(status.code)）：\(status.message)")
                }
                paymentConfirmed = WasherOrder.paidFromStatus(status)
                if paymentConfirmed || orderClosed || invalidatePaymentLinks {
                    alipayURL = nil
                    alipayTargets = []
                }
                message = paymentConfirmed ? "支付已确认" : "未确认支付，可重新获取支付宝支付信息。"
                failed = false
            }
        } catch {
            message = error.localizedDescription
            failed = true
        }
    }
    func retryPayment(preferred: String? = nil) async {
        guard !busy, !orderID.isEmpty, !paymentConfirmed else { return }
        await refreshCurrentOrder()
        guard !paymentConfirmed, !orderClosed, !failed else { return }
        await loadChannels()
        if let channel = channels.first(where: { $0.channel == preferred }) ?? channels.first {
            await prepareAlipay(channel: channel)
        }
    }

    func scan() async {
        guard !busy, orderID.isEmpty else { return }
        guard let account, account.loggedIn else {
            message = "请先登录 U净"
            failed = true
            return
        }
        let qr = qrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !qr.isEmpty else { return }

        busy = true
        failed = false
        orderID = ""
        currentOrder = nil
        paymentConfirmed = false
        channels = []
        alipayURL = nil
        alipayTargets = []
        attempt = 0
        payRaw = ""
        programs = []
        selected = nil
        device = nil
        stepText = "识别设备…"
        defer { busy = false; stepText = "" }

        do {
            let result = try await UJingAPI.washerScan(token: account.token, qrCode: qr)
            guard let parsed = WasherOrder.device(result) else {
                message = "设备识别失败（code \(result.code)）：\(result.message.isEmpty ? "未返回可用设备" : result.message)"
                failed = true
                return
            }
            device = parsed
            // 与历史订单字段兼容；扫码未返回名称时使用本机别名，不把设备标识展示为名称。
            let payload = result.object?["result"] as? [String: Any] ?? [:]
            let parts = [payload["storeName"] as? String ?? "", payload["deviceNo"] as? String ?? ""].filter { !$0.isEmpty }
            let name = parts.isEmpty ? SavedWasher.nextLocalName(in: favorites) : parts.joined(separator: " · ")
            if !parsed.deviceID.isEmpty {
                let favorite = SavedWasher(id: parsed.deviceID, qr: qr, name: name)
                if let index = favorites.firstIndex(where: { $0.id == favorite.id }) {
                    favorites[index].qr = qr
                    if !parts.isEmpty { favorites[index].name = name }
                } else { favorites.append(favorite) }
                save()
            }
            guard parsed.orderEnabled else {
                message = parsed.reason.isEmpty ? "该设备暂不可用" : parsed.reason
                failed = true
                return
            }
            stepText = "读取套餐…"
            let programResult = try await UJingAPI.washerPrograms(
                token: account.token, deviceID: parsed.deviceID
            )
            programs = WasherOrder.programs(programResult)
            selected = programs.first
            addonSelection = [:]
            // 扫码响应可能没给门店，套餐响应里可能有
            if device?.storeID.isEmpty == true {
                let fromPrograms = WasherOrder.storeID(programResult)
                if !fromPrograms.isEmpty {
                    device = WasherOrder.Device(
                        deviceID: parsed.deviceID,
                        deviceTypeID: parsed.deviceTypeID,
                        storeID: fromPrograms,
                        orderEnabled: parsed.orderEnabled,
                        reason: parsed.reason
                    )
                }
            }
            message = programs.isEmpty ? "这台设备没有可用套餐" : ""
            failed = programs.isEmpty
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }

    func createOrder() async {
        guard !busy, orderID.isEmpty, let account, let device, let selected else { return }
        busy = true
        failed = false
        stepText = "下单…"
        defer { busy = false; stepText = "" }

        guard !device.storeID.isEmpty else {
            message = """
            这台机器没有返回门店信息，平台不会接受下单。
            请从洗衣房列表进入（而不是扫码）后重试，或稍后再扫一次。
            """
            failed = true
            return
        }

        do {
            let base = WasherOrder.createPayload(device: device, program: selected)
            // 加购项：feature.key = optionId（上游同款拼法）
            let payload = WasherAddons.merge(into: base, selections: addonSelection)
            let result = try await UJingAPI.washerCreateOrder(
                token: account.token, body: payload
            )
            guard result.ok || result.code == 1703 else {
                message = "下单失败（code \(result.code)）：\(result.message)"
                failed = true
                return
            }
            let id = WasherOrder.orderID(result)
            guard !id.isEmpty else {
                message = "服务端未返回可用订单号（code \(result.code)）：\(result.message)"
                failed = true
                return
            }
            orderID = id
            // 已存在订单不能冒用本次所选机器和套餐，按订单号恢复服务端信息。
            saved.draft = WasherDraft(orderID: id, qr: result.ok ? qrText : "",
                                     device: result.ok ? device : nil,
                                     program: result.ok ? selected : nil,
                                     addons: result.ok ? addonSelection : [:])
            if !result.ok {
                self.device = nil
                self.selected = nil
                addonSelection = [:]
                programs = []
            }
            save()
            await loadHistory()
            currentOrder = history.first { String($0.id) == id }
            message = "已下单（\(id)），正在获取支付信息…"
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
            return
        }
        // 洗衣机只走支付宝：下单成功后先问可用渠道，再按第一个渠道取参数
        await loadChannels()
        if let first = channels.first {
            await prepareAlipay(channel: first)
        }
    }

    /// 下拉：这一单可用哪些支付渠道
    func loadChannels() async {
        guard let account, !orderID.isEmpty else { return }
        busy = true
        stepText = "读取支付渠道…"
        defer { busy = false; stepText = "" }
        do {
            let result = try await UJingAPI.payMethods(
                token: account.token, orderID: orderID,
                subjectID: account.serviceSubjectID, deviceID: device?.deviceID ?? ""
            )
            channels = result.ok ? WasherOrder.alipayChannels(WasherOrder.payChannels(result)) : []
            if channels.isEmpty {
                message = "支付渠道不可用（code \(result.code)）：\(result.message.isEmpty ? "未返回可用支付宝渠道" : result.message)"
                failed = true
            }
        } catch {
            channels = []
            message = "支付渠道查询失败：\(error.localizedDescription)"
            failed = true
        }
    }

    /// 下单后直接取支付宝支付参数（洗衣机只走支付宝，没有小票余额这条路）
    func prepareAlipay(channel: WasherOrder.PayChannel) async {
        guard let account, !orderID.isEmpty, WasherOrder.alipayChannels([channel]).count == 1 else { return }
        busy = true
        failed = false
        stepText = "获取支付信息…"
        alipayURL = nil
        alipayTargets = []
        attempt = 0
        defer { busy = false; stepText = "" }

        do {
            let result = try await UJingAPI.washerPayArguments(
                token: account.token, orderID: orderID, channel: channel.channel, branchType: channel.branchType
            )
            payRaw = WasherOrder.describe(result)
            switch WasherOrder.payOutcome(result) {
            case .paid:
                // skipPay/jumpToQuery 只是查询提示，不能据此宣称支付成功。
                let status = try await UJingAPI.lastPayStatus(token: account.token, orderID: orderID)
                if WasherOrder.paidFromStatus(status) {
                    message = "支付成功"
                    paymentConfirmed = true
                    failed = false
                } else {
                    message = "尚未确认支付（code \(status.code)）：\(status.message)"
                    failed = true
                }
                alipayURL = nil
            case .needsAlipay(let orderInfo, let url):
                let candidates = AlipayLauncher.targets(orderInfo: orderInfo, url: url)
                if let target = candidates.first {
                    alipayTargets = candidates
                    alipayURL = target
                    message = "订单已创建，点「用支付宝支付」完成付款。"
                    failed = false
                } else {
                    message = "订单已创建，但支付参数里没有可用的唤起信息。"
                    failed = true
                }
            case .failed(let code, let text):
                message = text.isEmpty ? "取支付参数失败（\(code)）" : "取支付参数失败（\(code)）：\(text)"
                failed = true
            }
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }


}

private enum UJingAPIErrorForWasher: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

private struct WasherHistoryView: View {
    @ObservedObject var state: WasherOrderState
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List(state.history) { order in
            Button {
                if state.openHistoryOrder(order) { dismiss() }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(order.deviceText).foregroundStyle(.primary)
                    Text(order.statusText).foregroundStyle(.secondary)
                    Text(order.createAtText).font(.caption).foregroundStyle(.secondary)
                }
            }.disabled(state.busy || (!state.orderID.isEmpty && state.orderID != String(order.id)))
        }
        .navigationTitle("洗衣订单")
    }
}
