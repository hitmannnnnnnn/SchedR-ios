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

// ⚠️ 关于「选座」的边界（别被模型误导）
//
// 上游 `SeatRepository` 还有三块能力，iOS 版**有意不实现**：
//   · 时段切片 `slots(roomId:day:)` / `intervals(...)`
//   · 每个座位的占用区间 `usedTimes(...)`
//   · 真正的选座提交 `reserve(...)`
//
// 原因：
//   1. 这些接口要学习通 Cookie，我没有可用账号，拿不到一条真实响应；
//      上游对时段的解析还是从 HTML/文本里正则抠出来的，服务端一改就废。
//   2. 选座是**会产生真实占座的行为**，我无法验证副作用，宁可不做。
//
// 所以这里只保留「列出房间与空闲数」——它由 `SeatAPI.parseRooms` 解析，
// 并且有真实的未登录响应样本（Tests/Fixtures/seat_not_logged_in.json）。
//
// 之前这里还有 SeatInterval / SeatSlot / SeatBusyInterval / DayPlan 四个类型，
// 是从上游照抄过来但从未被任何代码引用的空脚手架 —— 留着只会让人以为
// 「选座已经实现了」。已删除。
