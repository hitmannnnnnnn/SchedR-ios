import SwiftUI

/// 座位预约：选时段 → 选座位号 → 提交。
///
/// 提交流程完全照页面来：先 prepareSession（room/info → captcha/type → risk/check → 取盐），
/// 再用「参数排序 + 盐」的 md5 签名提交。少任何一步都会被服务端当成「页面会话对不上」，
/// 回 303「页面停留过久」。
struct SeatBookingSheet: View {
    let room: SeatRoom
    let day: String
    /// 该时段已被占用的座位号（用于置灰）
    let usedSeatNumbers: Set<String>

    @Environment(\.dismiss) private var dismiss

    @State private var slots: [(start: String, end: String)] = []
    @State private var slotIndex = 0
    @State private var seatNumber = ""
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false

    private var capacity: Int { max(room.capacity, 0) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("房间", value: room.name)
                    LabeledContent("日期", value: day)
                    if !room.openText.isEmpty {
                        LabeledContent("开放时间", value: room.openText)
                    }
                }

                Section {
                    if slots.isEmpty {
                        Text("这个房间没有可约时段")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("时段", selection: $slotIndex) {
                            ForEach(slots.indices, id: \.self) { index in
                                Text("\(slots[index].start) – \(slots[index].end)").tag(index)
                            }
                        }
                    }
                } header: {
                    Text("时段")
                } footer: {
                    Text("按 30 分钟切片。每天 22:00 之后才放次日的号，太早提交会被服务端拒绝。")
                }

                Section {
                    TextField("座位号", text: $seatNumber)
                        .keyboardType(.numberPad)
                    if capacity > 0 {
                        Text("这台房间共 \(capacity) 个座位；已被占用的座位号提交会被拒绝。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("座位")
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().controlSize(.small) }
                            Text(busy ? "提交中…" : "提交预约").fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(busy || slots.isEmpty || seatNumber.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("预约成功后可在「我的预约」里签到或退座。")
                }

                if !message.isEmpty {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(failed ? .red : .secondary)
                    }
                }
            }
            .navigationTitle("预约座位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { prepare() }
        }
    }

    private func prepare() {
        let open = room.openText.split(separator: "-").first.map(String.init) ?? "08:00"
        let close = room.openText.split(separator: "-").last.map(String.init) ?? "22:00"
        slots = SeatBooking.timeSlots(open: open, close: close)
        slotIndex = 0
    }

    private func submit() async {
        guard slotIndex < slots.count else { return }
        let slot = slots[slotIndex]
        let seat = seatNumber.trimmingCharacters(in: .whitespaces)
        guard !seat.isEmpty else { return }

        busy = true
        failed = false
        message = ""
        defer { busy = false }

        guard let salt = await SeatAPI.prepareSession(roomID: room.id, day: day) else {
            message = "拿不到选座页的盐：可能是学习通登录态过期，或这个房间当天不可预约。"
            failed = true
            return
        }
        do {
            let text = try await SeatAPI.submitSeat(
                roomID: room.id, day: day,
                start: slot.start, end: slot.end,
                seatNum: seat, salt: salt
            )
            switch SeatBooking.parseSubmit(text) {
            case .success:
                message = "预约成功：\(room.name) \(slot.start)–\(slot.end) · \(seat) 号"
                failed = false
            case .outsideWindow(let detail):
                message = "这个时段现在约不了（服务端拒绝了这次提交）。\n常见原因：每天 22:00 之后才放次日号，或该时段已不在可约窗口。\n服务端原文：\(detail)"
                failed = true
            case .failed(let detail):
                message = "预约失败：\(detail)"
                failed = true
            }
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            failed = true
        }
    }
}
