import SwiftUI

/// 座位图：把座位按行列画出来，点一个位置即可选中座位号。
///
/// ## 数据来源（实测过的）
///
/// 座位布局来自 `data/apps/seatengine/seatgrid/roomid`。2026-12 实测该接口
/// 对本校返回的是 `{"data":{"seatDatas":[]},"success":true}` —— **服务端没有下发布局**。
///
/// 所以这里的做法是：
///   · 有布局（`seatDatas` 非空）→ 按它画；
///   · 没布局 → 按房间容量生成 1…N，并用 `getusedseatnums` 查「选中时段」的
///     **真实占用座位号**标灰。之前直接把全图当空闲（全蓝），会误导用户去点一个
///     其实已被占的座位 —— 那个是 bug，不是数据延迟。
struct SeatMapView: View {
    let room: SeatRoom
    let day: String
    /// 已知被占用的座位号（来自列表页的粗略统计，作为兜底）
    let usedSeatNumbers: Set<String>
    /// 当前选中的时段范围；有它才能查到该时段的真实占用
    let range: (start: String, end: String)?
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var seats: [SeatGrid.Seat] = []
    @State private var loading = true
    @State private var note = ""
    @State private var rawSnippet = ""
    @State private var hasLayout = false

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
                        Text(hasLayout
                             ? "布局来自服务端。灰色表示已被占用。"
                             : "服务端没有下发座位布局，这里按座位数 1–\(seats.count) 排列；灰色是该时段已被占用的座位号。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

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

                    if !rawSnippet.isEmpty {
                        Text("接口原文（排障）：\n\(rawSnippet)")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .textSelection(.enabled)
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

    private func load() async {
        loading = true
        defer { loading = false }

        // ① 布局（可能为空数组）
        var layout: [SeatGrid.Seat] = []
        do {
            let raw = try await SeatAPI.seatGrid(roomID: room.id)
            rawSnippet = String(raw.prefix(300))
            layout = SeatGrid.parse(raw) ?? []
            hasLayout = !layout.isEmpty
        } catch {
            note = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        // ② 选中时段的真实占用
        var used = usedSeatNumbers
        if let range {
            if let fetched = try? await SeatAPI.usedSeatNumbers(
                roomID: room.id, day: day, start: range.start, end: range.end
            ) {
                used = fetched
            }
        }

        if !layout.isEmpty {
            seats = layout.map { seat in
                var copy = seat
                if used.contains(seat.number) { copy.occupied = true }
                return copy
            }
            return
        }

        // ③ 没有布局：按容量生成，用真实占用标灰
        let capacity = max(room.capacity, 0)
        guard capacity > 0 else {
            note = "服务端没有下发座位布局，房间也没有返回座位数"
            seats = []
            return
        }
        seats = (1...capacity).map { number in
            let text = String(number)
            return SeatGrid.Seat(number: text, occupied: used.contains(text))
        }
    }
}
