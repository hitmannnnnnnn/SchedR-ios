import Foundation

/// 我的预约的排序与折叠规则（纯逻辑，便于测试）。
enum SeatReserveOrder {

    /// 最近的排在前面：先比预约开始时间，再比创建时间
    static func sorted<T>(
        _ items: [T],
        start: (T) -> Int64,
        created: (T) -> Int64
    ) -> [T] {
        items.sorted { a, b in
            let startA = start(a), startB = start(b)
            if startA != startB { return startA > startB }
            return created(a) > created(b)
        }
    }

    /// 折叠时只给前 `limit` 条；`expanded` 为真时全给
    static func visible<T>(_ items: [T], expanded: Bool, limit: Int = 2) -> [T] {
        guard !expanded, limit > 0, items.count > limit else { return items }
        return Array(items.prefix(limit))
    }

    /// 折叠时被隐藏的条数
    static func hiddenCount<T>(_ items: [T], expanded: Bool, limit: Int = 2) -> Int {
        guard !expanded, limit > 0 else { return 0 }
        return max(items.count - limit, 0)
    }
}
