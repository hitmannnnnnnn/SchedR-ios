import Foundation

/// 座位图解析（容错）。
///
/// ⚠️ 诚实说明：`seatengine/seatgrid/roomid` 的**真实响应结构我没有样本**。
/// 上游只在调试里 dump 过它，没有解析代码。所以这里按几种常见形态做容错，
/// 解析不出来时由界面显示原文片段，一次就能对齐字段 —— 不猜着渲染错误的座位。
enum SeatGrid {

    struct Seat: Identifiable, Equatable {
        var number: String
        var occupied: Bool
        var id: String { number }
    }

    /// 依次尝试：数组元素含 seatNum/seatNo/number 字段。
    /// 返回 nil 表示「结构不认识」，调用方应退回按容量生成。
    static func parse(_ text: String) -> [Seat]? {
        guard let data = text.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        // 常见的几种承载位置
        let candidates: [Any?] = [
            // ★ 真实字段名（2026-12 实测）：{"data":{"seatDatas":[...]}}
            (root["data"] as? [String: Any])?["seatDatas"],
            root["data"],
            (root["data"] as? [String: Any])?["seats"],
            (root["data"] as? [String: Any])?["seatList"],
            root["seats"],
        ]
        for candidate in candidates {
            if let array = candidate as? [Any] {
                let seats = array.compactMap { seat(from: $0) }
                if !seats.isEmpty { return seats }
            }
            // data 里再套一层 { seats: [...] }
            if let dict = candidate as? [String: Any] {
                for key in ["seatDatas", "seats", "seatList", "list", "grid"] {
                    if let array = dict[key] as? [Any] {
                        let seats = array.compactMap { seat(from: $0) }
                        if !seats.isEmpty { return seats }
                    }
                }
            }
        }
        return nil
    }

    static func seat(from element: Any) -> Seat? {
        guard let item = element as? [String: Any] else { return nil }
        let number = firstNonEmpty(
            string(item["seatNum"]), string(item["seatNo"]),
            string(item["number"]), string(item["name"])
        )
        guard !number.isEmpty else { return nil }
        // 占用判定：status 非 0 / used=true / disable=1 都算占用
        let status = int(item["status"])
        let occupied = status != 0
            || bool(item["used"])
            || bool(item["occupied"])
            || int(item["disable"]) == 1
        return Seat(number: number, occupied: occupied)
    }

    private static func string(_ any: Any?) -> String {
        if let text = any as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    private static func int(_ any: Any?) -> Int {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String, let value = Int(text) { return value }
        return 0
    }

    private static func bool(_ any: Any?) -> Bool {
        if let value = any as? Bool { return value }
        if let number = any as? NSNumber { return number.boolValue }
        if let text = any as? String { return text == "true" || text == "1" }
        return false
    }

    private static func firstNonEmpty(_ values: String...) -> String {
        values.first { !$0.isEmpty } ?? ""
    }
}
