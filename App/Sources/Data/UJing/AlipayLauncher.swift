import Foundation
import UIKit

/// 拉起支付宝 App 完成支付（不依赖支付宝 SDK）。
///
/// ## 原理
///
/// 支付宝「App 支付」的本质：服务端用商户私钥签好 `orderInfo`
/// （`alipay.trade.app.pay` 的参数串），客户端把它交给支付宝 App 处理。
/// 官方 SDK 内部做的也就是拼一个 URL 再打开：
///
///     alipays://platformapi/startapp?appId=20000067&url=<percent-encoded orderInfo>
///
/// 所以不集成 SDK 也能唤起收银台 —— 前提有两个：
///   1. 服务端返回的确实是 App 支付签名串（`orderInfo`），不是网页地址；
///   2. 手机上装了支付宝。
///
/// ## 支付结果怎么确认
///
/// 不依赖回跳 scheme（那需要额外注册并处理 `openURL`），
/// 而是用服务端的 `app/payment/{orderId}/lastPayStatus` 轮询，
/// `status == "3"` 即支付成功。这样即使支付宝回跳被系统拦住，也能确认结果。
///
/// ## 已知风险（明确写在这里）
///
/// `alipays://platformapi/startapp` 是长期存在但**未公开承诺稳定**的唤起方式；
/// 支付宝改规则时可能失效。失效时的表现是「点了没反应」或「支付宝打开首页」，
/// 不会造成重复扣款 —— 扣款只发生在支付宝收银台里。
enum AlipayLauncher {

    /// 支付宝 App 支付的入口 appId（官方收银台的固定值）
    static let cashierAppID = "20000067"

    /// 由 orderInfo（签名串）拼出唤起 URL（整串百分号编码）
    static func payURL(orderInfo: String) -> URL? {
        guard let encoded = encodedOrderInfo(orderInfo) else { return nil }
        return URL(string: "alipays://platformapi/startapp?appId=\(cashierAppID)&url=\(encoded)")
    }

    /// 支付宝 SDK 的真实做法：只转义少量字符，**不**把 `&` `=` 转义
    /// （`stringByAddingPercentEscapesUsingEncoding` 就是这样）。
    /// 有些版本的收银台只认这种形态，整串编码反而解析不出来 → 白屏。
    static func payURLMinimalEncoding(orderInfo: String) -> URL? {
        let raw = normalizedOrderInfo(orderInfo)
        guard !raw.isEmpty else { return nil }
        var escaped = raw
        for (from, to) in [(" ", "%20"), ("\n", ""), ("#", "%23"), ("+", "%2B")] {
            escaped = escaped.replacingOccurrences(of: from, with: to)
        }
        return URL(string: "alipays://platformapi/startapp?appId=\(cashierAppID)&url=\(escaped)")
    }

    /// 原样透传（**不解码、不编码**）。
    ///
    /// ★ 服务端返回的 orderInfo 本身就可能已经是百分号编码的（实测：
    ///   `biz_content=%7B%22time_expire%22%3A%222026-12-07+02%3A09%3A22%22…`），
    ///   其中空格用 `+` 表示。这种串必须原样交给支付宝：
    ///   · 解码后再编码，会把 `+` 变成 `%2B`，支付宝解出来是字面 `+` 而不是空格，
    ///     `time_expire` 变形 → RSA2 校验失败 → **收银台白屏**；
    ///   · 也只有原样透传才能让 `%7B` 这类转义保持有效。
    static func payURLRaw(orderInfo: String) -> URL? {
        let raw = orderInfo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return URL(string: "alipays://platformapi/startapp?appId=\(cashierAppID)&url=\(raw)")
    }

    /// 依次尝试的候选地址：
    ///   ① 服务端直接给的链接（alipays:// 或 http(s)）
    ///   ② 整串编码
    ///   ③ 只转义少量字符（SDK 同款）
    ///   ④ 原样透传
    /// 依次 `open`，第一个成功的就用它 —— 不同版本的支付宝收银台接受形态不同。
    static func targets(orderInfo: String, url: String) -> [URL] {
        var list: [URL] = []
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedURL.lowercased().hasPrefix("alipays://"),
           let direct = URL(string: trimmedURL) {
            list.append(direct)
        } else if trimmedURL.lowercased().hasPrefix("http"),
                  let web = URL(string: trimmedURL) {
            // http(s) 收银台链接：交给系统浏览器
            list.append(web)
        }
        // 已经编码过的（带 %XX）必须原样透传，否则 `+` 会被当成空格编码错，签名对不上
        let alreadyEncoded = orderInfo.contains("%")
        let candidates: [URL?] = alreadyEncoded
            ? [payURLDoubleEncoded(orderInfo: orderInfo),
               payURLRaw(orderInfo: orderInfo),
               payURL(orderInfo: orderInfo),
               payURLMinimalEncoding(orderInfo: orderInfo)]
            : [payURL(orderInfo: orderInfo),
               payURLMinimalEncoding(orderInfo: orderInfo),
               payURLRaw(orderInfo: orderInfo)]
        for candidate in candidates {
            if let candidate, !list.contains(candidate) { list.append(candidate) }
        }
        return list
    }

    /// 在已编码的串上再编码一层（`%` → `%25`）。
    ///
    /// 支付宝对 `url` 参数的解码次数并不固定：有的版本解一次，
    /// 有的版本内部还会再解一次 —— 后者要求我们多编码一层。
    /// 实测（2026-12-07，充值单）单层编码白屏，所以这一种也要试。
    static func payURLDoubleEncoded(orderInfo: String) -> URL? {
        let raw = orderInfo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: "alipays://platformapi/startapp?appId=\(cashierAppID)&url=\(encoded)")
    }

    /// 轮流尝试：每次点击换下一个候选，界面上显示「第 n 种」。
    ///
    /// 为什么不是一次性全试：`UIApplication.open` 只要系统能交给支付宝就返回成功，
    /// 哪怕支付宝那边解析失败、只显示白屏。所以「自动重试」在这里没有意义，
    /// 必须由人看到结果后手动换下一个 —— 这就是这个函数的用途。
    static func openRotating(
        _ targets: [URL], attempt: inout Int, completion: @escaping (Int, Int, Bool) -> Void
    ) {
        guard !targets.isEmpty else { completion(0, 0, false); return }
        let index = attempt % targets.count
        attempt = (index + 1) % targets.count
        UIApplication.shared.open(targets[index], options: [:]) { ok in
            completion(index + 1, targets.count, ok)
        }
    }

    /// 逐个尝试打开，返回是否有一个成功
    static func openFirstAvailable(_ targets: [URL], completion: @escaping (Bool) -> Void) {
        guard let first = targets.first else { completion(false); return }
        UIApplication.shared.open(first, options: [:]) { ok in
            if ok {
                completion(true)
            } else {
                openFirstAvailable(Array(targets.dropFirst()), completion: completion)
            }
        }
    }

    /// 整串编码（先解码还原，避免二次编码）
    private static func encodedOrderInfo(_ orderInfo: String) -> String? {
        let raw = normalizedOrderInfo(orderInfo)
        guard !raw.isEmpty else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed)
    }

    /// 已经是百分号编码的先还原成原始串
    private static func normalizedOrderInfo(_ orderInfo: String) -> String {
        let trimmed = orderInfo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("%"), let decoded = trimmed.removingPercentEncoding {
            return decoded
        }
        return trimmed
    }

    /// 服务端直接给的 `alipays://` 链接（当面付/授权页那种）
    static func directURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("alipays://") else { return nil }
        return URL(string: trimmed)
    }

    /// 从「支付参数」结果里挑出可用的唤起地址：
    /// 优先 `url`（服务端已给现成链接），其次由 `orderInfo` 拼。
    static func resolve(orderInfo: String, url: String) -> URL? {
        targets(orderInfo: orderInfo, url: url).first
    }

    /// 支付轮询：`lastPayStatus` 的 `status == "3"` 表示成功
    static func isPaid(_ result: UJingAPI.UJingResult) -> Bool {
        guard result.ok, let data = result.object else { return false }
        let status = (data["status"] as? String)
            ?? (data["status"] as? NSNumber)?.stringValue
            ?? ""
        return status == "3"
    }
}
