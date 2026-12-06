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
