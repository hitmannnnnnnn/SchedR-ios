import SwiftUI

/// 座位预约：先看有没有学习通登录态，再列房间。
///
/// 只做「查看」这一步 —— 选座涉及提交订单、可能有违约风险，
/// 在拿到真机可验证的接口样本之前不做。
struct SeatListView: View {
    @State private var rooms: [SeatRoom] = []
    @State private var errorText: String?
    @State private var loading = false
    @State private var day: Date = Date()
    @State private var hasSession = false
    /// 房间 id → 该时段空闲座位数（nil 表示查询失败/未知）
    @State private var freeSeats: [String: Int] = [:]
    /// 统计空闲数用的时段（今天用当前时间所在的半小时，其他日期用上午 9 点）
    @State private var windowText = ""
    /// 正在预约的房间
    @State private var bookingRoom: SeatRoom?
    /// 我的预约
    @State private var reserves: [(id: String, seatNum: String, room: String, status: Int)] = []

    private var dayText: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: day)
    }

    var body: some View {
        List {
            Section {
                DatePicker("日期", selection: $day, displayedComponents: .date)
                    .onChange(of: day) { _, _ in load() }
            }

            if !hasSession {
                Section {
                    Label("需要先在「学习通」里登录", systemImage: "person.badge.key")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    NavigationLink {
                        XuexitongView()
                    } label: {
                        Label("打开学习通登录", systemImage: "graduationcap")
                    }
                } footer: {
                    Text("登录成功后回到这一页，会自动带上登录态。")
                }
            }

            if loading {
                Section {
                    HStack {
                        ProgressView()
                        Text("正在读取房间…").font(.footnote)
                    }
                }
            }

            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if hasSession {
                Section {
                    NavigationLink {
                        MyReservesView()
                    } label: {
                        Label("我的预约", systemImage: "list.bullet.clipboard")
                    }
                }
            }

            if hasSession && !rooms.isEmpty {
                Section {
                    ForEach(rooms) { room in
                        roomRow(room)
                    }
                } header: {
                    Text("可预约区域（\(rooms.count)）")
                }
            } else if hasSession && !loading && errorText == nil {
                Section {
                    ContentUnavailableView(
                        "这一天没有可预约区域",
                        systemImage: "chair.lounge",
                        description: Text("换个日期试试")
                    )
                }
            }
        }
        .navigationTitle("座位预约")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $bookingRoom) { room in
            SeatBookingSheet(room: room, day: dayText, usedSeatNumbers: [])
        }
        .refreshable { load() }
        .task { load() }
    }

    // MARK: - 行与空位

    @ViewBuilder
    private func roomRow(_ room: SeatRoom) -> some View {
        Button {
            bookingRoom = room
        } label: {
        VStack(alignment: .leading, spacing: 3) {
            Text(room.name).font(.subheadline.weight(.medium))
            HStack(spacing: 10) {
                if !room.openText.isEmpty {
                    Label(room.openText, systemImage: "clock")
                }
                if let free = freeSeats[room.id] {
                    Label("空闲 \(free)", systemImage: "chair.largest.unsupported")
                        .foregroundStyle(free > 0 ? Color.green : Color.secondary)
                }
                if room.capacity > 0 {
                    Label("共 \(room.capacity) 座", systemImage: "chair")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    /// 统计空位用的时段。
    ///
    /// 区域列表接口本身**不返回空位数**（上游也是 `available = -1`），
    /// 空位要靠 `getusedseatnums` 按房间+时段查。
    /// 看今天时用「当前时间所在的那个半小时」，看其他日期时固定用上午 9:00–9:30，
    /// 这样同一个时段口径下，换日期就能看出差别。
    private func window(for day: String) -> (start: String, end: String, label: String)? {
        let isToday = day == dayText
        let calendar = Calendar.current
        let now = Date()
        if isToday {
            let comps = calendar.dateComponents([.hour, .minute], from: now)
            let hour = comps.hour ?? 9
            let minute = (comps.minute ?? 0) < 30 ? 0 : 30
            let startMin = hour * 60 + minute
            let endMin = startMin + 30
            // 闭馆（22:00）之后不再统计：这个时间点没有可约时段
            guard endMin <= 22 * 60 else { return nil }
            let text = String(format: "%02d:%02d–%02d:%02d",
                              startMin / 60, startMin % 60, endMin / 60, endMin % 60)
            return (String(format: "%02d:%02d", startMin / 60, startMin % 60),
                    String(format: "%02d:%02d", endMin / 60, endMin % 60), text)
        }
        return ("09:00", "09:30", "09:00–09:30")
    }

    /// 并发查询每间房的空位数（最多 4 个并发，避免把对方服务器打爆）
    private func loadAvailability(day: String, rooms snapshot: [SeatRoom]) async {
        guard !snapshot.isEmpty else {
            freeSeats = [:]
            return
        }
        guard let w = window(for: day) else {
            // 已闭馆：不再统计（否则会算出一个 22:00–22:30 的无意义窗口）
            freeSeats = [:]
            windowText = ""
            return
        }
        windowText = w.label

        var result: [String: Int] = [:]
        await withTaskGroup(of: (String, Int?).self) { group in
            var iterator = snapshot.makeIterator()
            var inFlight = 0
            let limit = 4
            func addNext() {
                if let room = iterator.next() {
                    group.addTask {
                        let used = try? await SeatAPI.usedSeatNumbers(
                            roomID: room.id, day: day, start: w.start, end: w.end
                        )
                        guard let used else { return (room.id, nil) }
                        return (room.id, max(room.capacity - used.count, 0))
                    }
                    inFlight += 1
                }
            }
            for _ in 0..<limit { addNext() }
            while inFlight > 0 {
                if let (id, free) = await group.next() {
                    inFlight -= 1
                    if let free { result[id] = free }
                    addNext()
                }
            }
        }
        freeSeats = result
    }

    private func load() {
        guard !loading else { return }
        loading = true
        errorText = nil
        freeSeats = [:]
        hasSession = XuexitongCookieBridge.hasSession()

        guard hasSession else {
            loading = false
            rooms = []
            return
        }

        let day = dayText
        Task {
            do {
                let fetched = try await SeatAPI.fetchRooms(day: day)
                rooms = fetched
                await loadAvailability(day: day, rooms: fetched)
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? "读取失败"
                rooms = []
            }
            loading = false
        }
    }
}

#Preview {
    NavigationStack { SeatListView() }
}
