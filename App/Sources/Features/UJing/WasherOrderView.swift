import SwiftUI
import VisionKit

/// 洗衣下单：扫码 → 选套餐 → 下单 → 小票余额支付。
///
/// 整个流程都照上游 `UJingViewModel` 的字段名与判定写，没有自创接口。
/// 支付只走「小票余额」（ticketPay）：支付宝通道在 iOS 上没有 SDK 注册，
/// 服务端若坚持返回支付宝参数，这里会**明确说明做不到**，而不是假装成功。
struct WasherOrderView: View {
    @Environment(AppModel.self) private var model
    @StateObject private var state = WasherOrderState()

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
                .disabled(state.busy)
            } header: {
                Text("设备")
            } footer: {
                Text("扫洗衣机机身上的二维码，识别成功后会直接列出套餐。")
            }

            if let device = state.device {
                Section {
                    LabeledContent("设备", value: device.deviceID)
                    LabeledContent("状态", value: device.orderEnabled ? "可下单" : (device.reason.isEmpty ? "不可用" : device.reason))
                    if !device.storeID.isEmpty {
                        LabeledContent("门店", value: device.storeID)
                    }
                } header: {
                    Text("识别结果")
                }
            }

            if !state.programs.isEmpty {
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
                             ? String(format: "已勾选加购，合计 %.2f 元，会一起计入本次费用。", Double(extra) / 100)
                             : "默认不加购；勾选后会加进本次订单。")
                    }
                }

                Section {
                    Button {
                        state.confirmOrder = true
                    } label: {
                        HStack {
                            Spacer()
                            Text(state.orderID.isEmpty ? "下单" : "已下单：\(state.orderID)")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(state.busy || state.selected == nil || !(state.device?.orderEnabled ?? false))

                    if !state.orderID.isEmpty {
                        Button {
                            Task { await state.pay() }
                        } label: {
                            if state.busy { ProgressView().controlSize(.small) }
                            Text(state.busy ? state.stepText : "用小票余额支付")
                        }
                        .disabled(state.busy)

                        if let url = state.alipayURL {
                            Button {
                                UIApplication.shared.open(url)
                                Task { await state.pollPaid() }
                            } label: {
                                Label("用支付宝支付", systemImage: "arrow.up.right.square")
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                } header: {
                    Text("下单与支付")
                } footer: {
                    Text("支付走小票余额（ticketPay）。若平台要求支付宝，iOS 无法完成 —— 那一步会明确提示。")
                }
            }

            if !state.message.isEmpty {
                Section {
                    Text(state.message)
                        .font(.footnote)
                        .foregroundStyle(state.failed ? .red : .secondary)
                }
            }

            Section {
                LabeledContent("余额", value: state.account?.balanceText ?? "—")
            } footer: {
                Text("洗衣费用从 U净 余额（小票）扣。余额不足时平台会返回业务码，这里会原样显示。")
            }
        }
        .navigationTitle("洗衣下单")
        .navigationBarTitleDisplayMode(.inline)
        .task { state.bind() }
        .confirmationDialog(
            "确定下单？",
            isPresented: $state.confirmOrder,
            titleVisibility: .visible
        ) {
            Button("下单（\(state.selected?.priceText ?? "")）") {
                Task { await state.createOrder() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("套餐：\(state.selected?.name ?? "未选择")。下单后还需要支付，费用从 U净 余额扣。")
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
    @Published var orderID = ""
    /// 可拉起支付宝的地址（拿到 orderInfo 时生成）
    @Published var alipayURL: URL?
    @Published var busy = false
    @Published var stepText = ""
    @Published var message = ""
    @Published var failed = false
    @Published var confirmOrder = false
    @Published var showScanner = false
    @Published var account: UJingAccount?

    private let store = UJingStore()

    func bind() {
        account = store.account()
    }

    func scan() async {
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
        programs = []
        selected = nil
        device = nil
        stepText = "识别设备…"
        defer { busy = false; stepText = "" }

        do {
            let result = try await UJingAPI.washerScan(token: account.token, qrCode: qr)
            guard let parsed = WasherOrder.device(result) else {
                message = result.message.isEmpty ? "未识别到洗衣机" : result.message
                failed = true
                return
            }
            device = parsed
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
        guard let account, let device, let selected else { return }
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
                message = result.message.isEmpty ? "下单失败（\(result.code)）" : result.message
                failed = true
                return
            }
            let id = WasherOrder.orderID(result)
            guard !id.isEmpty else {
                message = "下单成功但服务端没返回订单号"
                failed = true
                return
            }
            orderID = id
            message = "已下单（\(id)），请继续支付"
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }

    func pay() async {
        guard let account, !orderID.isEmpty else { return }
        busy = true
        failed = false
        stepText = "支付中…"
        defer { busy = false; stepText = "" }

        do {
            let result = try await UJingAPI.washerPayArguments(
                token: account.token, orderID: orderID, channel: "ticketPay"
            )
            switch WasherOrder.payOutcome(result) {
            case .paid:
                message = "支付成功（小票余额已扣）"
                failed = false
                await refreshBalance()
            case .needsAlipay(let orderInfo, let url):
                if let target = AlipayLauncher.resolve(orderInfo: orderInfo, url: url) {
                    alipayURL = target
                    message = "订单已创建，点下面的「用支付宝支付」完成付款。"
                    failed = false
                } else {
                    message = """
                    平台要求支付宝支付，但返回的支付参数里没有可用的唤起信息。
                    订单已创建但未支付，可在官方 App 里继续支付。
                    """
                    failed = true
                }
            case .failed(let code, let text):
                message = text.isEmpty ? "支付失败（\(code)）" : "支付失败（\(code)）：\(text)"
                failed = true
            }
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }

    /// 拉起支付宝后轮询 `lastPayStatus`，最多等 60 秒
    func pollPaid() async {
        guard let account, !orderID.isEmpty else { return }
        busy = true
        failed = false
        stepText = "等待支付结果…"
        defer { busy = false; stepText = "" }

        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let result = try? await UJingAPI.lastPayStatus(
                token: account.token, orderID: orderID
            ) else { continue }
            if AlipayLauncher.isPaid(result) {
                message = "支付成功"
                failed = false
                alipayURL = nil
                await refreshBalance()
                return
            }
        }
        message = "还没查到支付结果。如果已经付过，稍后点「用小票余额支付」再查一次；未支付的订单会按平台规则失效。"
        failed = true
    }

    private func refreshBalance() async {
        guard let account else { return }
        if let result = try? await UJingAPI.balance(
            token: account.token, subjectID: account.serviceSubjectID
        ), let parsed = UJingModels.balance(result) {
            store.updateAccount { $0.balanceFen = parsed.totalFen }
            self.account?.balanceFen = parsed.totalFen
        }
    }
}
