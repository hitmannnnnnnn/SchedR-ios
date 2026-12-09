import SwiftUI

/// 座位号和停用状态来自官方配置，占用按所选起止时间计算；失败不生成可选座位。
struct SeatMapView: View {
    let room: SeatRoom
    let day: String
    /// 当前选中的时段范围；有它才能查到该时段的真实占用
    let range: (start: String, end: String)?
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var seats: [SeatGrid.Seat] = []
    @State private var loading = true
    @State private var note = ""

    private let columns = 8

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if loading {
                        HStack { Spacer(); ProgressView(); Spacer() }
                            .padding(.top, 40)
                    } else if seats.isEmpty {
                        ContentUnavailableView(
                            "没有可显示的座位",
                            systemImage: "chair.lounge",
                            description: Text(note.isEmpty ? "这个房间没有返回座位布局" : note)
                        )
                    } else {
                        if let range {
                            Text("\(day) · \(range.start)–\(range.end)")
                                .font(.caption).foregroundStyle(.secondary)
                        }

                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns),
                            spacing: 6
                        ) {
                            ForEach(seats) { seat in
                                Button {
                                    if !seat.occupied { onPick(seat.number) }
                                } label: {
                                    Text(seat.number)
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .frame(maxWidth: .infinity, minHeight: 30)
                                        .background(
                                            seat.occupied
                                                ? Color.secondary.opacity(0.20)
                                                : Color.accentColor.opacity(0.15),
                                            in: RoundedRectangle(cornerRadius: 6)
                                        )
                                        .foregroundStyle(seat.occupied ? Color.secondary : Color.accentColor)
                                }
                                .buttonStyle(.plain)
                                .disabled(seat.occupied)
                            }
                        }
                    }

                }
                .padding()
            }
            .navigationTitle("座位图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    @MainActor
    private func load() async {
        loading = true
        seats = []
        defer { loading = false }
        do {
            guard let range else { throw SeatAPI.SeatError.message("请先选择起始时间和结束时间") }
            let plan = try await SeatAPI.dayPlan(roomID: room.id, day: day)
            let used = try plan.occupied(start: range.start, end: range.end)
            guard plan.availableSlots().contains(where: { $0.start == range.start }) else {
                throw SeatAPI.SeatError.message("所选时段已开始，请重新选择时间")
            }
            seats = plan.numbers.map {
                SeatGrid.Seat(number: $0, occupied: used.contains(SeatDayPlan.key($0) ?? ""))
            }
        } catch {
            note = error.localizedDescription
        }
    }
}
