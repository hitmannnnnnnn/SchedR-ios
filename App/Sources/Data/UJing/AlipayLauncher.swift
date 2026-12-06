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

    /// 完全不编码的形态（个别渠道要求原样透传）
    static func payURLRaw(orderInfo: String) -> URL? {
        let raw = normalizedOrderInfo(orderInfo)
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
        for candidate in [payURL(orderInfo: orderInfo),
                          payURLMinimalEncoding(orderInfo: orderInfo),
                          payURLRaw(orderInfo: orderInfo)] {
            if let candidate, !list.contains(candidate) { list.append(candidate) }
        }
        return list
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
