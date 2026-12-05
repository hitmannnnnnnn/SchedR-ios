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

            if hasSession && !rooms.isEmpty {
                Section("可预约区域（\(rooms.count)）") {
                    ForEach(rooms) { room in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(room.name).font(.subheadline.weight(.medium))
                            HStack(spacing: 10) {
                                if !room.openText.isEmpty {
                                    Label(room.openText, systemImage: "clock")
                                }
                                if room.capacity > 0 {
                                    Label("\(room.capacity) 座", systemImage: "chair")
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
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
        .refreshable { load() }
        .task { load() }
    }

    private func load() {
        guard !loading else { return }
        loading = true
        errorText = nil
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
