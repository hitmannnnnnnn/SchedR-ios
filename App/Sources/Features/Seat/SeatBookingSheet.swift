import SwiftUI

/// 明确选择起止时间，选座与提交前均读取真实占用。
struct SeatBookingSheet: View {
    let room: SeatRoom
    let day: String

    @Environment(\.dismiss) private var dismiss

    @State private var slots: [(start: String, end: String)] = []
    @State private var startTime = ""
    @State private var endTime = ""
    @State private var loading = true

    @State private var seatNumber = ""
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false
    @State private var showSeatMap = false

    private var capacity: Int { max(room.capacity, 0) }

    private var endTimes: [String] {
        guard let first = slots.firstIndex(where: { $0.start == startTime }) else { return [] }
        var result: [String] = []
        for index in first..<slots.count {
            if index > first && slots[index - 1].end != slots[index].start { break }
            result.append(slots[index].end)
        }
        return result
    }

    private var currentRange: (start: String, end: String)? {
        guard endTimes.contains(endTime) else { return nil }
        return (startTime, endTime)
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

                Section("时间") {
                    if loading {
                        ProgressView("正在读取可约时间…")
                    } else if slots.isEmpty {
                        Text("这一天没有可约时段").foregroundStyle(.secondary)
                    } else {
                        Picker("起始时间", selection: $startTime) {
                            ForEach(slots.map(\.start), id: \.self) { Text($0).tag($0) }
                        }
                        Picker("结束时间", selection: $endTime) {
                            ForEach(endTimes, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }

                Section {
                    HStack {
                        TextField("座位号", text: $seatNumber)
                            .keyboardType(.numberPad)
                        if capacity > 0 {
                            Button("座位图") { showSeatMap = true }
                                .disabled(currentRange == nil || loading || busy)
                                .buttonStyle(.borderless)
                        }
                    }
                    if capacity > 0 {
                        Text("这个房间共 \(capacity) 个座位。也可以打开座位图点位置。")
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
                    .disabled(busy || loading || currentRange == nil || seatNumber.trimmingCharacters(in: .whitespaces).isEmpty)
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
            .disabled(busy)
            .navigationTitle("预约座位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await prepare() }
            .onChange(of: startTime) { _, _ in
                if !endTimes.contains(endTime) { endTime = endTimes.first ?? "" }
                seatNumber = ""
            }
            .onChange(of: endTime) { _, _ in seatNumber = "" }
            .sheet(isPresented: $showSeatMap) {
                SeatMapView(
                    room: room, day: day,
                    range: currentRange
                ) { number in
                    seatNumber = number
                    showSeatMap = false
                }
            }
        }
    }

    @MainActor
    private func prepare() async {
        loading = true
        defer { loading = false }
        do {
            let plan = try await SeatAPI.dayPlan(roomID: room.id, day: day)
            slots = plan.availableSlots()
            startTime = slots.first?.start ?? ""
            endTime = slots.first?.end ?? ""
        } catch {
            slots = []
            failed = true
            message = error.localizedDescription
        }
    }

    @MainActor
    private func submit() async {
        guard let range = currentRange else { return }
        let seat = seatNumber.trimmingCharacters(in: .whitespaces)
        guard !seat.isEmpty else { return }

        busy = true
        failed = false
        message = ""
        defer { busy = false }

        do {
            let plan = try await SeatAPI.dayPlan(roomID: room.id, day: day)
            guard let key = SeatDayPlan.key(seat), plan.numbers.contains(where: { SeatDayPlan.key($0) == key }),
                  !(try plan.occupied(start: range.start, end: range.end)).contains(key),
                  plan.availableSlots().contains(where: { $0.start == range.start }) else {
                throw SeatAPI.SeatError.message("该座位或时段已不可预约，请重新选座")
            }
        } catch {
            message = error.localizedDescription
            failed = true
            return
        }
        guard let salt = await SeatAPI.prepareSession(roomID: room.id, day: day) else {
            message = "拿不到选座页的盐：可能是学习通登录态过期，或这个房间当天不可预约。"
            failed = true
            return
        }
        do {
            let text = try await SeatAPI.submitSeat(
                roomID: room.id, day: day,
                start: range.start, end: range.end,
                seatNum: String(format: "%03d", Int(seat) ?? 0), salt: salt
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
