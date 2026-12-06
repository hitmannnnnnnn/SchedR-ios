import SwiftUI

/// 座位图：把座位按行列画出来，点一个位置即可选中座位号。
///
/// ## 关于数据可靠性的说明
///
/// 座位布局来自 `data/apps/seatengine/seatgrid/roomid?roomId=&fidEnc=`。
/// **我没有这个接口的真实样本**（上游只在一处调试里 dump 过它，没有解析代码），
/// 所以解析器只能按常见形态容错：优先找带 `seatNum` 的数组；
/// 找不到就退回「按容量从 1 排到 N，占用情况用 getusedseatnums 的结果标灰」。
/// 解析失败时界面会把原文片段显示出来，便于一次就对齐字段。
struct SeatMapView: View {
    let room: SeatRoom
    let day: String
    /// 已知被占用的座位号
    let usedSeatNumbers: Set<String>
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var seats: [SeatGrid.Seat] = []
    @State private var loading = true
    @State private var note = ""
    @State private var rawSnippet = ""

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
                                                ? Color.secondary.opacity(0.18)
                                                : Color.accentColor.opacity(0.15),
                                            in: RoundedRectangle(cornerRadius: 6)
                                        )
                                        .foregroundStyle(seat.occupied ? Color.secondary : Color.accentColor)
                                }
                                .buttonStyle(.plain)
                                .disabled(seat.occupied)
                            }
                        }
                        Text("灰色表示已被占用。点一个蓝色座位用它填座位号。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
        do {
            let result = try await SeatAPI.seatGrid(roomID: room.id)
            rawSnippet = String(result.raw.prefix(300))
            if let parsed = SeatGrid.parse(result.raw) {
                seats = parsed.map { seat in
                    var copy = seat
                    if usedSeatNumbers.contains(seat.number) { copy.occupied = true }
                    return copy
                }
            } else {
                // 兜底：按容量生成 1…N，用已知占用标灰
                let capacity = max(room.capacity, 0)
                if capacity > 0 {
                    seats = (1...capacity).map { number in
                        let text = String(number)
                        return SeatGrid.Seat(
                            number: text, occupied: usedSeatNumbers.contains(text)
                        )
                    }
                    note = "没有解析到布局，按座位数 1–\(capacity) 生成。"
                } else {
                    note = "接口没有返回可用的座位布局"
                }
            }
        } catch {
            note = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
