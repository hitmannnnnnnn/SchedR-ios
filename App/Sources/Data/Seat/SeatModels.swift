import Foundation

/// 一间可预约的房间（楼层 / 阅览区）。
struct SeatRoom: Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var openText: String
    var capacity: Int
    /// -1 表示列表接口不给这个值（未知），选了房间才有
    var available: Int
}

/// 一个可预约时段。
struct SeatInterval: Equatable, Hashable {
    var start: String
    var end: String
    var label: String { "\(start)-\(end)" }
}

/// 一个 30 分钟格子的情况；`freeSeats <= 0` 表示这一格已经约满。
struct SeatSlot: Equatable, Hashable {
    var start: String
    var end: String
    var freeSeats: Int
    var label: String { "\(start)-\(end)" }
    var full: Bool { freeSeats <= 0 }
}

/// 某个座位已被占用的区间。
///
/// 上游用 `Pair<Long, Long>`，Swift 的元组不满足 Equatable，这里换成结构体，
/// 语义完全一致（毫秒时间戳）。
struct SeatBusyInterval: Equatable, Hashable {
    var startMs: Int64
    var endMs: Int64
}

/// 选座页需要的全部数据：时段切片 + 每个座位已被占用的区间。
struct DayPlan: Equatable {
    var slots: [SeatSlot]
    var capacity: Int
    var startSeatNum: Int
    var reserves: [Int: [SeatBusyInterval]]

    static let empty = DayPlan(slots: [], capacity: 0, startSeatNum: 1, reserves: [:])

    /// 该座位在 [startMs, endMs) 内是否已被占。
    /// 半开区间相交判定与上游一致：`s < end && e > start`。
    func seatBusy(seatNum: Int, startMs: Int64, endMs: Int64) -> Bool {
        reserves[seatNum]?.contains { $0.startMs < endMs && $0.endMs > startMs } ?? false
    }
}
