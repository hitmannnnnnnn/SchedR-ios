import Foundation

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

    /// 由 orderInfo（签名串）拼出唤起 URL
    ///
    /// ## 为什么要先判断「是不是已经编码过」
    ///
    /// `url` 参数必须是**原始** `alipay.trade.app.pay?...` 串编码一次的结果。
    /// 有些服务端返回的 `orderInfo` 本身已经是百分号编码过的（里面带 `%3D`、`%26`），
    /// 这时再编码一次，支付宝解开后拿到的是 `app_id%3D...` 这种字符串，
    /// 解析不出订单 —— 表现就是**打开支付宝后白屏**。
    /// 所以：带 `%` 就先解码还原，再统一编码一次。
    static func payURL(orderInfo: String) -> URL? {
        let trimmed = orderInfo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var raw = trimmed
        if raw.contains("%"), let decoded = raw.removingPercentEncoding {
            raw = decoded
        }

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: "alipays://platformapi/startapp?appId=\(cashierAppID)&url=\(encoded)")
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
        if let direct = directURL(url) { return direct }
        return payURL(orderInfo: orderInfo)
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
