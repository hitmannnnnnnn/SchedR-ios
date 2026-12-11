import SwiftUI
import CryptoKit

/// 吹风机扫码、支付宝付款与 Cypress 蓝牙启动；实机能力以设备回包为准。
struct DryerOrderView: View {
    @StateObject private var state = DryerOrderState()
    @Environment(\.scenePhase) private var scenePhase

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
                        .disabled(state.busy || !state.orderID.isEmpty)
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
                        .disabled(state.busy || !state.orderID.isEmpty)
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
                        Text(state.busy ? state.stepText : "确认下单")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(state.busy || !state.orderID.isEmpty || state.selectedUnit?.idle != true || state.selectedTag == nil)
            } header: {
                Text("下单")
            } footer: {
                Text("请先检查蓝牙连接；付款后仍需点击启动吹风机。")
            }

            Section {
                Button("检查蓝牙连接") { Task { await state.checkBluetooth() } }
                    .disabled(state.busy || state.mac.isEmpty)
                if !state.orderID.isEmpty {
                    Button("刷新支付状态") { Task { await state.pollPaid() } }.disabled(state.busy)
                    if !state.paymentConfirmed {
                        Button("重新获取支付宝支付") { Task { await state.preparePayment() } }.disabled(state.busy)
                    } else {
                        Button("启动吹风机") { Task { await state.start() } }.disabled(state.busy)
                    }
                }
            }
            if state.alipayURL != nil {
                Section {
                    Button {
                        state.waitingForPaymentReturn = true
                        AlipayLauncher.openFirstAvailable(state.alipayTargets) { opened in
                            if !opened {
                                state.waitingForPaymentReturn = false
                                state.message = "无法打开支付宝，可重新获取支付参数后重试"
                                state.failed = true
                            }
                        }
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

        }
        .navigationTitle("吹风机")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && state.waitingForPaymentReturn {
                state.waitingForPaymentReturn = false
                Task { await state.pollPaid() }
            }
        }
        .task { if !state.orderID.isEmpty { await state.pollPaid() } }
        .sheet(isPresented: $state.showScanner) {
            ScannerView { code in
                state.qrText = code
                state.showScanner = false
                Task { await state.scan() }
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

    @Published var paymentConfirmed = false
    @Published var waitingForPaymentReturn = false
    @Published var mac = ""
    private let ble = DryerBluetooth()
    private var bluetoothChecked = false
    private let store = UJingStore()
    private struct Draft: Codable {
        var orderID: String
        var mac: String
        var hub: DryerOrder.Hub?
        var unit: DryerOrder.Unit?
        var tag: DryerOrder.PriceTag?
    }
    private var draftURL: URL {
        let account = store.account()
        let key = SHA256.hash(data: Data((account.mobile + "|" + String(account.userID)).utf8)).map { String(format: "%02x", $0) }.joined()
        return AppPaths.container.appendingPathComponent("dryer-" + key + ".json")
    }
    init() {
        if let draft = JsonFileStore.read(Draft.self, from: draftURL) {
            orderID = draft.orderID; mac = draft.mac; hub = draft.hub
            selectedUnit = draft.unit; selectedTag = draft.tag
            message = "已恢复订单，请刷新支付状态"
        }
    }
    private func saveDraft() {
        JsonFileStore.write(Draft(orderID: orderID, mac: mac, hub: hub, unit: selectedUnit, tag: selectedTag), to: draftURL)
    }

    func scan() async {
        guard !busy, orderID.isEmpty else { return }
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
            mac = devices.object?["macAddress"] as? String ?? ""
            bluetoothChecked = false
            units = DryerOrder.units(devices)
            selectedUnit = units.first(where: \.idle)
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

    /// 从支付宝返回只查询一次真实状态，未确认可重试，不锁住页面一分钟。
    func pollPaid() async {
        guard !busy, !orderID.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await UJingAPI.lastPayStatus(token: store.account().token, orderID: orderID)
            paymentConfirmed = AlipayLauncher.isPaid(result)
            if paymentConfirmed { alipayURL = nil; alipayTargets = [] }
            message = paymentConfirmed ? "支付已确认，请靠近设备启动" : "尚未确认支付（code \(result.code)）：\(result.message)"
            failed = !paymentConfirmed
        } catch { message = error.localizedDescription; failed = true }
    }

    func checkBluetooth() async {
        guard !busy, !mac.isEmpty else { return }
        busy = true
        message = "正在检查目标吹风机蓝牙…"
        defer { busy = false; ble.close() }
        do {
            try await ble.connect(mac: mac)
            bluetoothChecked = true
            message = "蓝牙连接与通知订阅通过；启动仍需付款后握手验证"
            failed = false
        } catch { bluetoothChecked = false; message = error.localizedDescription; failed = true }
    }

    func preparePayment() async {
        guard !busy, !orderID.isEmpty, !paymentConfirmed else { return }
        busy = true
        alipayURL = nil; alipayTargets = []
        defer { busy = false }
        do {
            let account = store.account()
            let status = try await UJingAPI.lastPayStatus(token: account.token, orderID: orderID)
            guard status.ok else { throw UJingAPI.UJingError.message(status.message, code: status.code) }
            if AlipayLauncher.isPaid(status) { paymentConfirmed = true; message = "支付已确认"; return }
            let channels = try await UJingAPI.payMethods(token: account.token, orderID: orderID, subjectID: account.serviceSubjectID, deviceID: selectedUnit?.id ?? "")
            guard channels.ok, let channel = WasherOrder.alipayChannels(WasherOrder.payChannels(channels)).first else {
                throw UJingAPI.UJingError.message("未返回可用支付宝渠道：" + channels.message, code: channels.code)
            }
            let result = try await UJingAPI.dryerPayArguments(token: account.token, orderID: orderID, channel: channel.channel, branchType: channel.branchType)
            switch DryerOrder.payOutcome(result) {
            case .needsAlipay(let info, let url):
                alipayTargets = AlipayLauncher.targets(orderInfo: info, url: url)
                alipayURL = alipayTargets.first
                guard alipayURL != nil else { throw UJingAPI.UJingError.message("未返回可用支付链接", code: result.code) }
                message = "订单已创建，请用支付宝付款"
                failed = false
            case .paid:
                let status = try await UJingAPI.lastPayStatus(token: account.token, orderID: orderID)
                paymentConfirmed = AlipayLauncher.isPaid(status)
                message = paymentConfirmed ? "支付已确认" : "尚未确认支付，可刷新或重试"
                failed = !paymentConfirmed
            case .failed(let code, let text): throw UJingAPI.UJingError.message(text, code: code)
            }
        } catch { message = error.localizedDescription; failed = true }
    }

    func start() async {
        guard !busy, paymentConfirmed, !orderID.isEmpty, let unit = selectedUnit else { return }
        busy = true
        failed = false
        message = "正在连接并握手…"
        defer { busy = false; ble.close() }
        let token = store.account().token
        let address = mac
        do {
            let paid = try await UJingAPI.lastPayStatus(token: token, orderID: orderID)
            guard AlipayLauncher.isPaid(paid) else { throw DryerBluetooth.Failure(text: "服务端未确认付款，不发送启动指令") }
            ble.report = { packages in
                let result = try await UJingAPI.dryerBluetooth(token: token, action: "dataReport", body: ["macAddress": address, "reportData": packages])
                guard result.ok else { throw UJingAPI.UJingError.message(result.message, code: result.code) }
            }
            try await ble.connect(mac: address)
            guard let handshake = DryerBluetooth.hex("00010100FFFFFFFF") else { return }
            try await ble.send([handshake])
            var frameNumber: UInt8 = 0
            for type in ["queryOrderStatus", "queryDeviceStatus"] {
                message = "同步设备状态…"
                let result = try await UJingAPI.dryerBluetooth(token: token, action: "commandInfoByType", body: ["type": type, "macAddress": address, "deviceIndex": unit.index])
                guard result.ok else { throw UJingAPI.UJingError.message(result.message, code: result.code) }
                let frames = try Self.commandFrames(result.object?["data"], number: frameNumber)
                frameNumber &+= 1
                try await ble.send(frames)
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
            message = "获取启动指令…"
            let result = try await UJingAPI.dryerBluetooth(token: token, action: "startWash", body: ["macAddress": address, "deviceIndex": unit.index, "orderId": orderID])
            guard result.ok else { throw UJingAPI.UJingError.message(result.message, code: result.code) }
            func rawFrames(_ command: Any?) throws -> [Data] {
                guard let object = command as? [String: Any] else { throw DryerBluetooth.Failure(text: "服务端未返回启动帧") }
                let nested = object["data"] as? [String: Any]
                guard let rows = (object["data"] as? [Any]) ?? (nested?["data"] as? [Any]), !rows.isEmpty else { throw DryerBluetooth.Failure(text: "服务端启动指令为空，未发送") }
                return try rows.map { row in
                    let object = row as? [String: Any]
                    let text = (row as? String) ?? (object?["packagePayload"] as? String) ?? (object?["frame"] as? String) ?? (object?["value"] as? String) ?? ""
                    guard let bytes = DryerBluetooth.hex(text) else { throw DryerBluetooth.Failure(text: "服务端指令格式无效") }
                    return bytes
                }
            }
            // 两组指令必须在写入前均校验成功，不补造任何指令内容。
            let orderFrames = try rawFrames(result.object?["orderCommand"])
            let washFrames = try rawFrames(result.object?["washCommand"])
            try await ble.send(orderFrames)
            try await ble.send(washFrames)
            try await Task.sleep(nanoseconds: 3_000_000_000)
            let status = try await UJingAPI.dryerStatus(token: token, subDeviceID: unit.id)
            let value = (status.object?["status"] as? NSNumber)?.intValue
            message = status.ok && value == 3 ? "设备状态已确认为运行中" : "设备已应答启动指令，运行状态尚未确认，请查看机器"
            failed = !(status.ok && value == 3)
        } catch { message = error.localizedDescription; failed = true }
    }

    static func commandFrames(_ value: Any?, number: UInt8) throws -> [Data] {
        guard let rows = value as? [[String: Any]], !rows.isEmpty, rows.count <= 255 else { throw DryerBluetooth.Failure(text: "服务端未下发状态同步指令") }
        return try rows.map { row in
            func numberValue(_ value: Any?) -> Int? {
                if let n = value as? NSNumber { return n.intValue }
                if let s = value as? String { return Int(s) ?? Int(s, radix: 16) }
                return nil
            }
            guard let seq = numberValue(row["packageSerialNum"]), (1...255).contains(seq),
                  let length = numberValue(row["packagePayLength"] ?? row["packageLength"]), (0...255).contains(length),
                  let text = row["packagePayload"] as? String, let payload = DryerBluetooth.hex(text) else { throw DryerBluetooth.Failure(text: "状态同步指令格式无效") }
            return Data([number, UInt8(rows.count), UInt8(seq), UInt8(length)]) + payload
        }
    }

    func createOrderAndPay() async {
        guard !busy, orderID.isEmpty else { return }
        guard bluetoothChecked else { message = "请先检查目标吹风机蓝牙连接"; failed = true; return }
        let account = store.account()
        guard account.loggedIn, let hub, let unit = selectedUnit, unit.idle, let tag = selectedTag else {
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

            self.orderID = orderID
            saveDraft()
            // 先保存订单号，支付失败只能重试原单，不能重复建单。
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
        if !self.orderID.isEmpty {
            Task { @MainActor in
                await Task.yield()
                await preparePayment()
            }
        }
    }
}
