import SwiftUI

/// 座位预约：先看有没有学习通登录态，再列房间。
struct SeatListView: View {
    @State private var rooms: [SeatRoom] = []
    @State private var errorText: String?
    @State private var loading = false
    @State private var day: Date = Date()
    @State private var hasSession = false
    @State private var bookingRoom: SeatRoom?
    @State private var requestID = UUID()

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
            SeatBookingSheet(room: room, day: dayText)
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

    private func load() {
        let revision = UUID()
        requestID = revision
        loading = true
        errorText = nil
        rooms = []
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
                guard requestID == revision else { return }
                rooms = fetched
            } catch {
                guard requestID == revision else { return }
                errorText = (error as? LocalizedError)?.errorDescription ?? "读取失败"
                rooms = []
            }
            guard requestID == revision else { return }
            loading = false
        }
    }
}

#Preview {
    NavigationStack { SeatListView() }
}
