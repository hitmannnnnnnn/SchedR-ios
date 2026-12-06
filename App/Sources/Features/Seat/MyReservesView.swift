import SwiftUI

/// 我的预约：签到 / 签退 / 退座 / 取消。
///
/// 动作与状态的对应关系照上游 `MyReservePage`：
///   0、9 待履约 → 取消（签到要扫码，iOS 侧用二维码内容走同一接口）
///   1    使用中 → 签退 / 退座
///   3、5 暂离/被监督 → 退座
/// 其它状态不给动作（已完成/已取消/违约）。
struct MyReservesView: View {
    @State private var reserves: [Reserve] = []
    @State private var loading = false
    @State private var busyID: String?
    @State private var message = ""
    @State private var failed = false
    /// 正在扫码的预约与签到类型（1 签到 / 2 回座）
    @State private var pendingScan: Reserve?
    @State private var pendingSignType = 1
    @State private var showScanner = false
    /// 拼好参数的签到页
    @State private var checkInURL: URL?
    @State private var checkInTitle = "扫码签到"
    /// 默认只显示最近两条，其余折叠
    @State private var showAll = false

    /// 折叠时显示几条
    private let collapsedCount = 2

    /// sheet(item:) 需要一个 Identifiable 的目标，URL 本身不是
    struct CheckInTarget: Identifiable {
        let url: URL
        let title: String
        var id: String { url.absoluteString }
    }

    struct Reserve: Identifiable, Equatable {
        var id: String
        var seatNum: String
        var room: String
        var roomID: String = ""
        var status: Int
        /// 预约起止（epoch 毫秒，服务端给的就是这个）
        var startMs: Int64 = 0
        var endMs: Int64 = 0
        /// 下单（创建预约）的时间；服务端没给就是 0
        var createMs: Int64 = 0

        /// 「预约于 12-06 21:28」；服务端没给创建时间就空
        var createdText: String {
            guard createMs > 0 else { return "" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MM-dd HH:mm"
            return formatter.string(from: Date(timeIntervalSince1970: Double(createMs) / 1000))
        }

        /// 时长（分钟）：endMs - startMs
        var durationMinutes: Int {
            guard startMs > 0, endMs > startMs else { return 0 }
            return Int((endMs - startMs) / 60_000)
        }

        /// 「1 小时 30 分」/「45 分钟」；没有时间就空
        var durationText: String {
            let minutes = durationMinutes
            guard minutes > 0 else { return "" }
            if minutes < 60 { return "\(minutes) 分钟" }
            let hours = minutes / 60
            let rest = minutes % 60
            return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
        }

        /// 「12-07 08:00 – 10:00」；没有时间就空
        var timeText: String {
            guard startMs > 0 else { return "" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MM-dd HH:mm"
            let start = formatter.string(from: Date(timeIntervalSince1970: Double(startMs) / 1000))
            formatter.dateFormat = "HH:mm"
            let end = formatter.string(from: Date(timeIntervalSince1970: Double(endMs) / 1000))
            return "\(start) – \(end)"
        }

        /// 状态文案照官方预约记录页
        var statusText: String {
            switch status {
            case 0, 9: return "待履约"
            case 1: return "使用中"
            case 2: return "已完成"
            case 3: return "暂离中"
            case 5: return "被监督中"
            case 7: return "已取消"
            case 4, 8: return "违约"
            default: return "状态 \(status)"
            }
        }

        /// 需要在网页里完成的动作（网页签到）：label + signType
        var scanAction: (label: String, signType: Int)? {
            switch status {
            case 0, 9: return ("扫码签到", 1)
            case 3, 5: return ("扫回座位", 2)
            default: return nil
            }
        }

        /// 直接调接口的动作（label, action 名）
        var actions: [(String, String)] {
            switch status {
            case 0, 9: return [("取消", "cancel")]
            case 1: return [("签退", "signlongback"), ("退座", "signlongout")]
            case 3, 5: return [("退座", "signlongout")]
            default: return []
            }
        }
    }

    var body: some View {
        List {
            if loading && reserves.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("正在查询…")
                        Spacer()
                    }
                }
            }

            if reserves.isEmpty && !loading {
                Section {
                    ContentUnavailableView(
                        "没有预约记录",
                        systemImage: "chair.lounge",
                        description: Text("在座位区域里点一行即可预约")
                    )
                }
            }

            ForEach(visibleReserves) { reserve in
                Section {
                    LabeledContent("座位", value: reserve.seatNum.isEmpty ? "—" : "\(reserve.seatNum) 号")
                    if !reserve.room.isEmpty {
                        LabeledContent("区域", value: reserve.room)
                    }
                    if !reserve.timeText.isEmpty {
                        LabeledContent("预约时间段", value: reserve.timeText)
                    }
                    if !reserve.durationText.isEmpty {
                        LabeledContent("时长", value: reserve.durationText)
                    }
                    if !reserve.createdText.isEmpty {
                        LabeledContent("预约于", value: reserve.createdText)
                    }
                    LabeledContent("状态", value: reserve.statusText)

                    if let scan = reserve.scanAction {
                        Button {
                            pendingScan = reserve
                            pendingSignType = scan.signType
                            showScanner = true
                        } label: {
                            Label(scan.label, systemImage: "qrcode.viewfinder")
                        }
                        .disabled(busyID != nil)
                    }

                    if !reserve.actions.isEmpty {
                        HStack(spacing: 12) {
                            ForEach(reserve.actions, id: \.1) { action in
                                Button(action.0) {
                                    Task { await perform(action.1, on: reserve) }
                                }
                                .buttonStyle(.borderless)
                                .disabled(busyID != nil)
                            }
                            if busyID == reserve.id {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                }
            }

            if reserves.count > collapsedCount {
                Section {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showAll.toggle() }
                    } label: {
                        Label(
                            showAll ? "收起历史预约" : "查看更多历史预约记录（还有 \(hiddenCount) 条）",
                            systemImage: showAll ? "chevron.up" : "clock.arrow.circlepath"
                        )
                    }
                }
            }

            if !message.isEmpty {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(failed ? .red : .secondary)
                }
            }

            Section {
                Button {
                    Task { await load() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(loading)

            }
        }
        .navigationTitle("我的预约")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showScanner) {
            ScannerView { code in
                showScanner = false
                handleScanned(code)
            }
        }
        .sheet(item: Binding(
            get: { checkInURL.map { CheckInTarget(url: $0, title: checkInTitle) } },
            set: { if $0 == nil { checkInURL = nil } }
        )) { target in
            SeatCheckInView(url: target.url, title: target.title)
        }
    }

    /// 按预约时间倒序（最近的在前）；折叠时只给两条
    private var visibleReserves: [Reserve] {
        SeatReserveOrder.visible(reserves, expanded: showAll, limit: collapsedCount)
    }

    /// 折叠时被隐藏的条数
    private var hiddenCount: Int {
        SeatReserveOrder.hiddenCount(reserves, expanded: showAll, limit: collapsedCount)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let result = try await SeatAPI.myReserves()
            switch result.outcome {
            case .parsed(let rows):
                reserves = rows.map {
                    Reserve(
                        id: $0.id, seatNum: $0.seatNum, room: $0.room,
                        roomID: $0.roomID, status: $0.status
                    )
                }
                reserves = SeatReserveOrder.sorted(
                    reserves, start: \.startMs, created: \.createMs
                )
                failed = false
                if rows.isEmpty { message = "" }
            case .noListField:
                reserves = []
                failed = true
                message = "服务端返回的数据无法识别，请稍后重试。"
            
            case .notJSON:
                reserves = []
                failed = true
                message = "需要重新登录学习通（返回的不是预约数据）。"
            }
        } catch {
            failed = true
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 扫码结果：必须是座位码，然后拼参数打开网页
    private func handleScanned(_ code: String) {
        guard let reserve = pendingScan else { return }
        guard SeatCheckIn.isSeatCode(code) else {
            failed = true
            message = "这不是座位二维码（应包含 \(SeatCheckIn.codePath)）"
            return
        }
        guard let url = SeatCheckIn.composeURL(
            scanned: code,
            seatNum: reserve.seatNum,
            reserveID: reserve.id,
            roomID: reserve.roomID,
            signType: pendingSignType
        ) else {
            failed = true
            message = "二维码内容无法拼成有效地址"
            return
        }
        failed = false
        message = ""
        checkInTitle = SeatCheckIn.title(for: pendingSignType)
        checkInURL = url
    }

    private func perform(_ action: String, on reserve: Reserve) async {
        busyID = reserve.id
        defer { busyID = nil }
        do {
            let text = try await SeatAPI.seatAction(action: action, id: reserve.id)
            // 服务端对成功也可能返回空体（与 U净 的 cancelOrder 类似），
            // 所以「没报错」就按成功处理，并把原文附上便于排障。
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            failed = false
            message = trimmed.isEmpty ? "操作已提交" : trimmed.prefix(160).description
            await load()
        } catch {
            failed = true
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
