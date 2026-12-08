import SwiftUI

/// 取水（饮水机）——**会花钱的操作**，所以每一步都要说清楚。
///
/// 流程（与上游一致）：
///   扫码/输入设备码 → 校验设备（切服务主体）→ 下单 → 轮询状态
///
/// 界面上刻意做到三件事：
///   · 下单前确认（写明「按机器计费」），避免误触
///   · 明确区分「没下成」与「下成了但设备没出水」
///   · 显示订单号，出问题时报给客服能对上
struct WaterTakeView: View {
    @Environment(AppModel.self) private var model

    @StateObject private var state = WaterTakeState()

    var body: some View {
        Form {
            Section {
                Button {
                    state.showScanner = true
                } label: {
                    Label(state.deviceCode.isEmpty ? "扫码取水" : "重新扫码", systemImage: "qrcode.viewfinder")
                        .fontWeight(.semibold)
                }
                if !state.deviceCode.isEmpty {
                    LabeledContent("设备", value: state.deviceLabel)
                }
                LabeledContent("余额", value: state.account?.balanceText ?? "—")
            } header: {
                Text("设备")
            } footer: {
                Text("扫饮水机上的二维码即可，不需要手输。")
            }

            Section {
                Button {
                    state.confirmTake = true
                } label: {
                    HStack {
                        Spacer()
                        if state.busy { ProgressView().controlSize(.small) }
                        Text(state.busy ? state.stepText : "取水")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(state.busy || state.deviceCode.trimmingCharacters(in: .whitespaces).isEmpty)

                if !state.orderID.isEmpty {
                    LabeledContent("订单号", value: state.orderID)
                        .font(.caption)
                }
                if !state.statusText.isEmpty {
                    Text(state.statusText)
                        .font(.footnote)
                        .foregroundStyle(state.failed ? .red : .secondary)
                }
            } header: {
                Text("取水")
            } footer: {
                Text("取水按机器计费，从 U净 余额里扣。下单成功后机器会直接出水。")
            }

            Section {
                LabeledContent("当前取水码", value: state.fixCode.displayCode)
                TextField("设置新的取水码", text: $state.newCode)
                    .autocorrectionDisabled()
                Button("保存取水码") {
                    Task { await state.saveFixCode(subjectID: state.account?.serviceSubjectID ?? 0) }
                }
                .disabled(state.busy || state.newCode.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text("取水码")
            } footer: {
                Text("取水码是取水时机器上要输的短码。查不到通常表示这台账号还没设置过。")
            }

            if !state.orders.isEmpty {
                Section("最近的饮水订单") {
                    ForEach(state.orders) { order in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(order.storeName).font(.subheadline)
                                Text("\(order.createAtText) · \(order.payModeName)")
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

            Section {
                Button("刷新状态") { Task { await state.reload() } }
                    .disabled(state.busy)
            }
        }
        .navigationTitle("取水")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $state.showScanner) {
            ScannerView { code in
                state.showScanner = false
                state.handleScan(code)
            }
        }
        .task { await state.bind(model: model) ; await state.reload() }
        .confirmationDialog(
            "确定下单取水？",
            isPresented: $state.confirmTake,
            titleVisibility: .visible
        ) {
            Button("下单取水（按机器计费）") {
                Task { await state.takeWater(model: model) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会从 U净 余额扣费（当前余额 \(state.account?.balanceText ?? "未知")）。")
        }
    }
}

/// 取水页的状态与动作。
///
/// 单独一个 ObservableObject：这页要跨多个 await 更新界面，
/// 塞进 View 的 @State 里会让逻辑和渲染混在一起。
@MainActor
final class WaterTakeState: ObservableObject {
    @Published var deviceCode: String = ""
    @Published var deviceLabel: String = ""
    @Published var showScanner = false
    /// 最近的饮水订单（从 U净 主页搬过来）
    @Published var orders: [UJingModels.WaterOrder] = []
    @Published var newCode: String = ""
    @Published var busy = false
    @Published var stepText = ""
    @Published var statusText = ""
    @Published var failed = false
    @Published var orderID = ""
    @Published var confirmTake = false
    @Published var account: UJingAccount?
    @Published var fixCode = UJingModels.WaterFixCode()

    private var store = UJingStore()
    private var model: AppModel?
    /// 上次切主体成功的会话（同设备 5 分钟内可复用，省一次校验）
    private var cachedSession: UJingModels.WaterSession?
    private var cachedAt = Date.distantPast
    private let runner = WaterOrderRunner()

    private var deviceFile: URL {
        AppPaths.container.appendingPathComponent("ujing_water_device.json")
    }

    /// 扫码结果：解析设备码 → 直接准备下单（页面不再显示二维码内容）
    func handleScan(_ raw: String) {
        switch WaterQRCode.parse(raw) {
        case .success(let parsed):
            deviceCode = parsed.deviceCode
            deviceLabel = "已识别（\(parsed.deviceCode)）"
            saveDeviceCode(parsed.deviceCode)
            failed = false
            statusText = ""
            // 返回取水页并显示识别结果，用户点击取水后再确认付费。
            cachedSession = nil
            confirmTake = false
        case .failure(let error):
            failed = true
            statusText = error.errorDescription ?? "无法识别的二维码"
        }
    }

    func bind(model: AppModel) {
        self.model = model
        account = store.account()
        if deviceCode.isEmpty, let saved = readDeviceCode() {
            deviceCode = saved
        }
    }

    func reload() async {
        guard let account, account.loggedIn else { return }
        do {
            let result = try await UJingAPI.waterFixCode(
                token: account.token, subjectID: account.serviceSubjectID
            )
            fixCode = UJingModels.waterFixCode(result)
        } catch {
            // 404 通常表示「还没设置过」，不该渲染成刺眼的失败
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if text.contains("404") {
                fixCode = UJingModels.WaterFixCode()
                statusText = "还没设置过取水码"
                failed = false
            } else {
                statusText = text
                failed = true
            }
        }

        // 订单列表单独拉，失败不影响主流程
        if let result = try? await UJingAPI.waterOrderList(token: account.token, limit: 5) {
            orders = UJingModels.waterOrders(result)
        }
    }

    func takeWater(model: AppModel) async {
        guard let account, account.loggedIn else {
            statusText = "请先登录 U净"
            failed = true
            return
        }
        let code = deviceCode.trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return }

        busy = true
        failed = false
        orderID = ""
        statusText = ""

        // 同设备 5 分钟内复用会话，省一次切主体（上游同款优化）
        let reuse = cachedSession.flatMap {
            WaterOrderRunner.reusable($0, deviceCode: code, at: cachedAt)
        }

        do {
            stepText = reuse == nil ? "正在校验设备…" : "正在下单…"
            let start = try await runner.start(
                token: account.token, deviceCode: code,
                subjectID: account.serviceSubjectID, cached: reuse
            )
            cachedSession = start.session
            cachedAt = Date()
            orderID = start.orderID
            saveDeviceCode(code)

            if start.session.balanceFen >= 0 {
                store.updateAccount { $0.balanceFen = start.session.balanceFen }
                self.account?.balanceFen = start.session.balanceFen
            }
            stepText = ""
            statusText = start.session.forceSmartCard
                ? "已受理 · 这台是一卡通模式，请在机器上刷卡出水"
                : "已受理 · 取水已启动，请直接接水"

            // 轮询确认（失败不影响「已下单」这个事实，只影响提示）
            stepText = "正在确认状态…"
            let final = try await runner.poll(
                token: account.token, orderID: start.orderID,
                onUpdate: { [weak self] state in
                    self?.statusText = Self.describe(state)
                }
            )
            statusText = Self.describe(final)
            failed = (final.phase == .timeout || final.phase == .cancelled)
            stepText = ""
        } catch {
            failed = true
            stepText = ""
            statusText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // 下单失败就丢掉会话缓存，下次老老实实重新校验
            cachedSession = nil
        }
        busy = false
    }

    func saveFixCode(subjectID: Int) async {
        guard let account, account.loggedIn else { return }
        let keyword = newCode.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await UJingAPI.waterFixCodeSet(
                token: account.token, subjectID: subjectID, keyword: keyword
            )
            if result.ok {
                newCode = ""
                statusText = "取水码已保存：\(keyword)"
                failed = false
                await reload()
            } else {
                statusText = result.message.isEmpty ? "保存失败（\(result.code)）" : result.message
                failed = true
            }
        } catch {
            statusText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }

    static func describe(_ state: UJingModels.WaterOrderState) -> String {
        switch state.phase {
        case .finished: return "取水完成"
        case .timeout: return "取水超时（可能没出水，余额会按平台规则处理）"
        case .cancelled: return "订单已取消"
        case .running: return "取水中…"
        case .unknown: return state.message.isEmpty ? "已受理，等待状态" : state.message
        }
    }

    // MARK: - 设备码持久化

    private struct DeviceRecord: Codable { var code: String }

    private func readDeviceCode() -> String? {
        JsonFileStore.read(DeviceRecord.self, from: deviceFile)?.code
    }

    private func saveDeviceCode(_ code: String) {
        JsonFileStore.write(DeviceRecord(code: code), to: deviceFile)
    }
}
