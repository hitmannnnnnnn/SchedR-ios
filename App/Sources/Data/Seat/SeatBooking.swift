import CryptoKit
import Foundation

/// 座位预约：签名、取盐、提交、我的预约。
///
/// ## 为什么必须照抄页面的那几步
///
/// 服务端要能对上「这次提交属于哪一次打开选座页」，靠的是页面里的一次性盐。
/// 上游评论里写得很清楚：少任何一步（room/info → captcha/type → risk/check → 取盐），
/// 提交都会回 303「页面停留过久」，而且这条 303 是泛化文案，
/// 实际含义是「每天 22:00 之后才放次日号」之类的可约时间窗问题。
///
/// 签名复刻页面 `submitVerify.verifyParam`：
///   `[k=v]` 按 key 排序依次拼接，**盐放在最末尾**，再取 md5。
/// 盐放最前面算出来的 md5 对不上。
enum SeatBooking {

    /// 提交参数（顺序无关，签名时会排序）
    static func submitParams(
        roomID: String, day: String, start: String, end: String, seatNum: String
    ) -> [(String, String)] {
        [
            ("roomId", roomID),
            ("day", day),
            ("startTime", start),
            ("endTime", end),
            ("seatNum", seatNum),
            ("captcha", ""),
            ("wyToken", ""),
            ("wfwEngineEnc", ""),
        ]
    }

    /// 签名：`[k=v]`（按 key 排序）+ `[salt]` 的 md5（小写十六进制）
    static func sign(salt: String, params: [(String, String)]) -> String {
        let sorted = params.sorted { $0.0 < $1.0 }
        var text = ""
        for (key, value) in sorted {
            text += "[\(key)=\(value)]"
        }
        text += "[\(salt)]"
        return md5Hex(text)
    }

    static func md5Hex(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 从选座页 HTML 里抠出盐。页面用的是 `<input id="submit_enc" value="...">`，
    /// 也见过 `submit_enc ... value="..."` 的写法，两种都试。
    static func extractSalt(_ html: String) -> String? {
        if let value = firstMatch(
            #"id="submit_enc"[^>]*value="([^"]*)""#, in: html
        ), !value.isEmpty {
            return value
        }
        if let value = firstMatch(
            #"submit_enc["']?\s*value=["']([^"']*)["']"#, in: html
        ), !value.isEmpty {
            return value
        }
        return nil
    }

    /// 页面里 `data-msg` 的提示（拿不到盐时它比空白页有用）
    static func pageMessage(_ html: String) -> String? {
        firstMatch(#"data-msg="([^"]*)""#, in: html).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// 提交结果
    enum SubmitResult: Equatable {
        case success
        case failed(message: String)
        /// 303 那条泛化文案：多半是可约时间窗问题（每天 22:00 后才放次日号）
        case outsideWindow(message: String)
    }

    static func parseSubmit(_ text: String) -> SubmitResult {
        guard let data = text.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failed(message: text.prefix(200).description)
        }
        let success = (root["success"] as? Bool)
            ?? ((root["success"] as? String) == "true")
        if success { return .success }
        let message = (root["msg"] as? String)
            ?? (root["message"] as? String)
            ?? ""
        if message.contains("303") || message.contains("超时") || message.contains("停留") {
            return .outsideWindow(message: message)
        }
        return .failed(message: message.isEmpty ? text.prefix(200).description : message)
    }

    /// 时段选择：从开放时间到关闭时间，按 30 分钟切（接口的 timeUnit 默认 30）
    static func timeSlots(
        open: String, close: String, step: Int = 30
    ) -> [(start: String, end: String)] {
        guard let openMin = minutes(open), let closeMin = minutes(close),
              closeMin > openMin, step > 0 else { return [] }
        var result: [(String, String)] = []
        var current = openMin
        while current + step <= closeMin {
            result.append((text(current), text(current + step)))
            current += step
        }
        return result
    }

    /// 当天已经过去、或**正在进行**的时段都不可约。
    ///
    /// 判定用「时段开始时间 >= 现在」：
    /// 已经开始的那一段即使还没结束也约不了（服务端同样会拒），
    /// 所以直接从列表里删掉，免得用户白点。
    static func availableSlots(
        _ slots: [(start: String, end: String)],
        now: Date,
        isToday: Bool,
        calendar: Calendar = .current
    ) -> [(start: String, end: String)] {
        guard isToday else { return slots }
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return slots.filter { slot in
            guard let start = minutes(slot.start) else { return true }
            return start >= nowMinutes
        }
    }

    /// 多段预约：把选中的若干段合成一次预约。
    ///
    /// 与上游一致 —— `start` 取第一段开始，`end` 取最后一段结束
    /// （中间有间隔也照传，服务端自己会校验）。
    static func mergeSelection(
        _ slots: [(start: String, end: String)], indices: Set<Int>
    ) -> (start: String, end: String)? {
        let picked = indices.filter { $0 >= 0 && $0 < slots.count }.sorted()
        guard let first = picked.first, let last = picked.last else { return nil }
        return (slots[first].start, slots[last].end)
    }

    /// 选中了几段、总时长（分钟），用于界面提示
    static func selectionSummary(
        _ slots: [(start: String, end: String)], indices: Set<Int>
    ) -> (segments: Int, minutes: Int)? {
        let picked = indices.filter { $0 >= 0 && $0 < slots.count }.sorted()
        guard let first = picked.first, let last = picked.last,
              let start = minutes(slots[first].start),
              let end = minutes(slots[last].end) else { return nil }
        return (picked.count, max(end - start, 0))
    }

    private static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else {
            return nil
        }
        return hour * 60 + minute
    }

    private static func text(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let captured = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[captured])
    }
}
