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

    struct Reserve: Identifiable, Equatable {
        var id: String
        var seatNum: String
        var room: String
        var status: Int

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

        /// 可执行的动作（label, action 名）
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

            ForEach(reserves) { reserve in
                Section {
                    LabeledContent("座位", value: reserve.seatNum.isEmpty ? "—" : "\(reserve.seatNum) 号")
                    if !reserve.room.isEmpty {
                        LabeledContent("区域", value: reserve.room)
                    }
                    LabeledContent("状态", value: reserve.statusText)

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
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let rows = try await SeatAPI.myReserves()
            reserves = rows.map {
                Reserve(id: $0.id, seatNum: $0.seatNum, room: $0.room, status: $0.status)
            }
            failed = false
        } catch {
            failed = true
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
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
