import SwiftUI

/// 吹风机下单：扫码 → 选机位 → 选档位 → 下单 → 取支付参数。
///
/// 说明（也显示在界面上，不藏着）：
/// 吹风机启动必须靠蓝牙写服务端下发的指令帧，而服务端只在**支付成功后**
/// 才下发帧。上游的吹风机支付只走支付宝（`orderInfo` + 支付宝 SDK），
/// iOS 上没有商户注册与 SDK —— 所以这一页能做到「下单 + 拿到支付参数」，
/// 支付与蓝牙启动在 iOS 上无法完成。
struct DryerOrderView: View {
    @StateObject private var state = DryerOrderState()

    var body: some View {
        Form {
            Section {
                TextField("机柜二维码内容（整条 URL）", text: $state.qrText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    state.showScanner = true
                } label: {
                    Label("扫码", systemImage: "qrcode.viewfinder")
                }
                Button {
                    Task { await state.scan() }
                } label: {
                    if state.busy { ProgressView().controlSize(.small) }
                    Text(state.busy ? state.stepText : "识别机柜")
                }
                .disabled(state.busy || state.qrText.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text("设备")
            } footer: {
                Text("二维码是 URL 形式，必须整条传入（只传设备码会报 1002）。")
            }

            if let hub = state.hub {
                Section {
                    LabeledContent("机柜", value: hub.hubDeviceID)
                    LabeledContent("可下单", value: hub.orderEnabled ? "是" : (hub.reason.isEmpty ? "否" : hub.reason))
                } header: {
                    Text("识别结果")
                }
            }

            if !state.units.isEmpty {
                Section {
                    ForEach(state.units) { unit in
                        Button {
                            state.selectedUnit = unit
                            Task { await state.loadModels() }
                        } label: {
                            HStack {
                                Text(unit.name).font(.subheadline)
                                Spacer()
                                Text(unit.statusText)
                                    .font(.caption)
                                    .foregroundStyle(unit.idle ? Color.green : Color.secondary)
                                if state.selectedUnit?.id == unit.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("机位（\(state.units.count)）")
                } footer: {
                    Text("选一个空闲机位，再选档位。")
                }
            }

            if !state.priceTags.isEmpty {
                Section {
                    ForEach(state.priceTags) { tag in
                        Button {
                            state.selectedTag = tag
                        } label: {
                            HStack {
                                Text(tag.name).font(.subheadline)
                                Spacer()
                                Text(tag.priceText).font(.caption.monospacedDigit())
                                if state.selectedTag?.id == tag.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("档位（\(state.priceTags.count)）")
                }
            }

            Section {
                Button {
                    Task { await state.createOrderAndPay() }
                } label: {
                    HStack {
                        Spacer()
                        if state.busy { ProgressView().controlSize(.small) }
                        Text(state.busy ? state.stepText : "下单并取支付参数")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(state.busy || state.selectedUnit == nil || state.selectedTag == nil)
            } header: {
                Text("下单")
            } footer: {
                Text("下单后会请求支付参数。若平台返回支付宝参数，iOS 无法完成支付；订单会待支付并按平台规则自动失效。")
            }

            if let url = state.alipayURL {
                Section {
                    Button {
                        AlipayLauncher.openFirstAvailable(state.alipayTargets) { _ in }
                        Task { await state.pollPaid() }
                    } label: {
                        Label("用支付宝支付", systemImage: "arrow.up.right.square")
                            .fontWeight(.semibold)
                    }
                } footer: {
                    Text("会跳到支付宝收银台。付完回到本页，会自动查询支付结果。")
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
                Text("""
                吹风机的「启动」必须靠蓝牙把服务端指令帧写进机柜，而服务端只在支付成功后下发帧。
                上游的吹风机支付只支持支付宝，iOS 没有相应 SDK，因此本页只能做到下单与取参数；
                蓝牙启动要等支付这条路打通后再实现（否则是写不出去的代码）。
                """)
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("吹风机")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $state.showScanner) {
            ScannerView { code in
                state.qrText = code
                state.showScanner = false
            }
        }
    }
}

@MainActor
final class DryerOrderState: ObservableObject {
    @Published var qrText = ""
    @Published var hub: DryerOrder.Hub?
    @Published var units: [DryerOrder.Unit] = []
    @Published var selectedUnit: DryerOrder.Unit?
    @Published var priceTags: [DryerOrder.PriceTag] = []
    @Published var selectedTag: DryerOrder.PriceTag?
    @Published var busy = false
    @Published var stepText = ""
    @Published var message = ""
    @Published var failed = false
    @Published var showScanner = false
    @Published var alipayURL: URL?
    @Published var alipayTargets: [URL] = []
    @Published var orderID = ""

    private let store = UJingStore()

    func scan() async {
        let account = store.account()
        guard account.loggedIn else {
            message = "请先登录 U净"
            failed = true
            return
        }
        let qr = qrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !qr.isEmpty else { return }

        busy = true
        failed = false
        units = []
        priceTags = []
        selectedUnit = nil
        selectedTag = nil
        stepText = "识别机柜…"
        defer { busy = false; stepText = "" }

        do {
            let result = try await UJingAPI.dryerScan(token: account.token, qrCode: qr)
            guard let parsed = DryerOrder.hub(result) else {
                message = result.message.isEmpty ? "未识别到吹风机" : result.message
                failed = true
                return
            }
            hub = parsed
            guard parsed.orderEnabled else {
                message = parsed.reason.isEmpty ? "该机柜暂不可用" : parsed.reason
                failed = true
                return
            }
            stepText = "读取机位…"
            let devices = try await UJingAPI.dryerDevices(
                token: account.token, hubID: parsed.hubDeviceID
            )
            units = DryerOrder.units(devices)
            selectedUnit = units.first(where: \.idle) ?? units.first
            message = units.isEmpty ? "这台机柜没读到机位信息" : ""
            failed = units.isEmpty
            if selectedUnit != nil { await loadModels() }
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }

    func loadModels() async {
        let account = store.account()
        guard account.loggedIn, let unit = selectedUnit else { return }
        do {
            let result = try await UJingAPI.dryerModels(
                token: account.token, subDeviceID: unit.id
            )
            let parsed = DryerOrder.priceTags(result)
            priceTags = parsed.tags
            selectedTag = parsed.tags.first { $0.id == parsed.defaultID } ?? parsed.tags.first
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }

    /// 拉起支付宝后轮询支付结果
    func pollPaid() async {
        let account = store.account()
        guard account.loggedIn, !orderID.isEmpty else { return }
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
                message = "支付成功（\(orderID)）"
                failed = false
                alipayURL = nil
                return
            }
        }
        message = "还没查到支付结果。如果已经付过，稍后再点一次「用支付宝支付」旁边的查询；未支付订单会按平台规则失效。"
        failed = true
    }

    func createOrderAndPay() async {
        let account = store.account()
        guard account.loggedIn, let hub, let unit = selectedUnit, let tag = selectedTag else {
            return
        }
        busy = true
        failed = false
        stepText = "下单…"
        defer { busy = false; stepText = "" }

        do {
            let payload = DryerOrder.createPayload(
                hubDeviceID: hub.hubDeviceID, unit: unit, priceTagID: tag.id
            )
            let created = try await UJingAPI.dryerCreateOrder(
                token: account.token,
                hubDeviceID: payload["hubDeviceId"] as? String ?? hub.hubDeviceID,
                subDeviceID: unit.id,
                priceTagID: tag.id
            )
            guard created.ok else {
                message = created.message.isEmpty ? "下单失败（\(created.code)）" : created.message
                failed = true
                return
            }
            let orderID = DryerOrder.orderID(created)
            guard !orderID.isEmpty else {
                message = "下单成功但没返回订单号"
                failed = true
                return
            }

            stepText = "取支付参数…"
            let payResult = try await UJingAPI.dryerPayArguments(
                token: account.token, orderID: orderID
            )
            switch DryerOrder.payOutcome(payResult) {
            case .paid:
                message = "已支付（订单 \(orderID)）"
                failed = false
            case .needsAlipay(let orderInfo, let url):
                self.orderID = orderID
                let candidates = AlipayLauncher.targets(orderInfo: orderInfo, url: url)
                if let target = candidates.first {
                    alipayTargets = candidates
                    alipayURL = target
                    message = "订单已创建（\(orderID)），点下面的「用支付宝支付」完成付款。"
                    failed = false
                } else {
                    message = "订单已创建（\(orderID)），但支付参数里没有可用的唤起信息。"
                    failed = true
                }
            case .failed(let code, let text):
                message = "支付参数获取失败（\(code)）：\(text)"
                failed = true
            }
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }
}
