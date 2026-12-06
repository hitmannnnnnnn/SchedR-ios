import Foundation

/// 我的预约的解析（纯函数，便于对着真实响应调）。
///
/// 之前把「不是 JSON」「JSON 但字段名不同」「真的没有记录」三种情况
/// 全部当成空列表返回 —— 用户看到的都是「没有预约记录」，
/// 根本无法判断是登录态过期还是解析错了。
/// 所以这里把失败原因单独带出来，界面可以原样显示服务端说了什么。
enum SeatReserveParser {

    struct Reserve: Equatable {
        var id: String
        var seatNum: String
        var room: String
        var roomID: String
        var status: Int
        var startMs: Int64 = 0
        var endMs: Int64 = 0
        /// 下单（创建预约）的时间；服务端没给就是 0
        var createMs: Int64 = 0
    }

    enum Outcome: Equatable {
        case parsed([Reserve])
        /// 能解析成 JSON，但没有列表字段（把顶层 keys 带出来便于对齐）
        case noListField(keys: [String], snippet: String)
        /// 根本不是 JSON（多半是登录页或风控页）
        case notJSON(snippet: String)
    }

    /// 列表字段名在各地版本不完全一致，按可能性依次尝试
    static let listKeys = ["reserveList", "list", "records", "rows", "reserves"]

    static func parse(_ text: String) -> Outcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .notJSON(snippet: "（空响应）")
        }
        guard let data = trimmed.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .notJSON(snippet: String(trimmed.prefix(200)))
        }

        let payload = root["data"] as? [String: Any]
        for key in listKeys {
            if let list = payload?[key] as? [Any] {
                return .parsed(list.compactMap { item(from: $0) })
            }
            // 也有版本把数组直接放在顶层
            if let list = root[key] as? [Any] {
                return .parsed(list.compactMap { item(from: $0) })
            }
        }

        // data 本身就是数组的情况
        if let list = root["data"] as? [Any] {
            return .parsed(list.compactMap { item(from: $0) })
        }

        let keys = (payload?.keys.map { $0 } ?? root.keys.map { $0 }).sorted()
        return .noListField(keys: keys, snippet: String(trimmed.prefix(200)))
    }

    static func item(from element: Any) -> Reserve? {
        guard let item = element as? [String: Any] else { return nil }
        let id = string(item["id"])
        guard !id.isEmpty else { return nil }
        let room = ["firstLevelName", "secondLevelName", "thirdLevelName"]
            .compactMap { string(item[$0]).nonEmpty }
            .joined(separator: " · ")
        return Reserve(
            id: id,
            seatNum: string(item["seatNum"]),
            room: room.isEmpty ? string(item["roomName"]) : room,
            roomID: string(item["roomId"]),
            status: int(item["status"]),
            startMs: int64(item["startTime"]),
            endMs: int64(item["endTime"]),
            // 真实响应里目前没有创建时间字段；有就显示，没有就留空（不编造）
            createMs: int64(
                item["createTime"] ?? item["createdAt"] ?? item["addTime"] ?? item["createAt"]
            )
        )
    }

    private static func string(_ any: Any?) -> String {
        if let text = any as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    private static func int64(_ any: Any?) -> Int64 {
        if let number = any as? NSNumber { return number.int64Value }
        if let text = any as? String, let value = Int64(text) { return value }
        return 0
    }

    private static func int(_ any: Any?) -> Int {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String, let value = Int(text) { return value }
        return 0
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
