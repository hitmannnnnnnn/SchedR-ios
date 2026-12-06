import SwiftUI

/// 预约座位：可选多段（一次约连续几个小时）、当天的过去时段自动隐藏、
/// 也可以打开座位图挑位置。
///
/// 提交流程照页面来：先 prepareSession（room/info → captcha/type → risk/check → 取盐），
/// 再用「参数排序 + 盐」的 md5 签名提交。
struct SeatBookingSheet: View {
    let room: SeatRoom
    let day: String
    /// 该时段已被占用的座位号（用于置灰）
    let usedSeatNumbers: Set<String>

    @Environment(\.dismiss) private var dismiss

    @State private var allSlots: [(start: String, end: String)] = []
    @State private var slots: [(start: String, end: String)] = []
    @State private var selected: Set<Int> = []
    @State private var seatNumber = ""
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false
    @State private var showSeatMap = false

    private var capacity: Int { max(room.capacity, 0) }

    private var summary: (segments: Int, minutes: Int)? {
        SeatBooking.selectionSummary(slots, indices: selected)
    }

    /// 当前选中的时段范围（座位图据此查真实占用）
    private var currentRange: (start: String, end: String)? {
        SeatBooking.mergeSelection(slots, indices: selected)
    }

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
                        Text("这一天已经没有可约时段了")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(slots.indices, id: \.self) { index in
                            Button {
                                toggle(index)
                            } label: {
                                HStack {
                                    Text("\(slots[index].start) – \(slots[index].end)")
                                        .font(.subheadline.monospacedDigit())
                                    Spacer()
                                    if selected.contains(index) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                // 整行都能点：只给文字加 Button 时，点在行内空白处没反应
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("时段（可多选）")
                } footer: {
                    if let summary {
                        Text("已选 \(summary.segments) 段，共 \(summary.minutes) 分钟；提交时按第一段开始到最后一段结束一起约。")
                    } else {
                        Text("点第一段是开始，再点后面任意一段即可约成一段跨多小时的预约。当天的过去时段已隐藏。")
                    }
                }

                Section {
                    HStack {
                        TextField("座位号", text: $seatNumber)
                            .keyboardType(.numberPad)
                        if capacity > 0 {
                            Button("座位图") { showSeatMap = true }
                                .buttonStyle(.borderless)
                        }
                    }
                    if capacity > 0 {
                        Text("这台房间共 \(capacity) 个座位。也可以打开座位图点位置。")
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
                    .disabled(busy || selected.isEmpty || seatNumber.trimmingCharacters(in: .whitespaces).isEmpty)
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
            .sheet(isPresented: $showSeatMap) {
                SeatMapView(
                    room: room, day: day,
                    usedSeatNumbers: usedSeatNumbers,
                    range: currentRange
                ) { number in
                    seatNumber = number
                    showSeatMap = false
                }
            }
        }
    }

    private func prepare() {
        let open = room.openText.split(separator: "-").first.map(String.init) ?? "08:00"
        let close = room.openText.split(separator: "-").last.map(String.init) ?? "22:00"
        allSlots = SeatBooking.timeSlots(open: open, close: close)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let isToday = formatter.string(from: Date()) == day
        slots = SeatBooking.availableSlots(allSlots, now: Date(), isToday: isToday)
        selected = []
    }

    /// 点是选/取消；连续多段由 mergeSelection 合成一次预约
    private func toggle(_ index: Int) {
        if selected.contains(index) {
            selected.remove(index)
        } else {
            selected.insert(index)
        }
    }

    private func submit() async {
        guard let range = SeatBooking.mergeSelection(slots, indices: selected) else { return }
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
                start: range.start, end: range.end,
                seatNum: seat, salt: salt
            )
            switch SeatBooking.parseSubmit(text) {
            case .success:
                message = "预约成功：\(room.name) \(range.start)–\(range.end) · \(seat) 号"
            case .outsideWindow(let detail):
                message = """
                这个时段现在约不了（服务端拒绝了这次提交）。
                常见原因：每天 22:00 之后才放次日号，或该时段已不在可约窗口。
                服务端原文：\(detail)
                """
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
