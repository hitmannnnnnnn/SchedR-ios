import Foundation
import UIKit

/// 拉起微信完成支付（不依赖微信 SDK）。
///
/// ## 诚实前提（务必读）
///
/// 微信 App 支付要求 `appid` 是**微信开放平台的移动应用**，并且该应用与
/// 调用方绑定（包名/Bundle ID + 签名）。我们是自签名 sideload 的第三方 App，
/// **没有**这个绑定关系，所以即使把参数拼成 `weixin://app/<appid>/pay/?...`，
/// 微信也有可能拒绝（表现为「无法发起支付」或直接回到桌面）。
///
/// 因此这里只做「服务端给了微信参数就按官方格式拼出来试着打开」，
/// 并把结果原样反馈；不作为承诺。
///
/// 参数结构（服务端 `payInfo` 里的字段，渠道 wechatPay）：
///   appid / partnerid / prepayid / noncestr / timestamp / package / sign
enum WeChatLauncher {

    /// 从支付参数里取出微信所需字段
    struct Params: Equatable {
        var appID: String
        var partnerID: String
        var prepayID: String
        var nonceStr: String
        var timeStamp: String
        var package: String
        var sign: String

        var complete: Bool {
            !appID.isEmpty && !partnerID.isEmpty && !prepayID.isEmpty
                && !nonceStr.isEmpty && !timeStamp.isEmpty && !sign.isEmpty
        }
    }

    /// 解析服务端返回的微信支付参数（`data.payInfo` 或平铺在 `data`）
    static func params(_ result: UJingAPI.UJingResult) -> Params? {
        guard result.ok else { return nil }
        var source = result.object?["payInfo"] as? [String: Any]
        if source == nil, let text = result.object?["payInfo"] as? String {
            source = WasherOrder.jsonObject(text)
        }
        guard let data = source ?? result.object else { return nil }
        let params = Params(
            appID: string(data["appid"] ?? data["appId"] ?? data["app_id"]),
            partnerID: string(data["partnerid"] ?? data["partnerId"]),
            prepayID: string(data["prepayid"] ?? data["prepayId"]),
            nonceStr: string(data["noncestr"] ?? data["nonceStr"]),
            timeStamp: string(data["timestamp"] ?? data["timeStamp"]),
            package: string(data["package"] ?? data["packageValue"]),
            sign: string(data["sign"])
        )
        return params.complete ? params : nil
    }

    /// 微信 App 支付的唤起链接
    static func payURL(_ params: Params) -> URL? {
        var components = URLComponents()
        components.scheme = "weixin"
        components.host = "app"
        components.path = "/\(params.appID)/pay/"
        components.queryItems = [
            URLQueryItem(name: "noncestr", value: params.nonceStr),
            URLQueryItem(name: "partnerid", value: params.partnerID),
            URLQueryItem(name: "prepayid", value: params.prepayID),
            URLQueryItem(name: "package", value: params.package.isEmpty ? "Sign=WXPay" : params.package),
            URLQueryItem(name: "timestamp", value: params.timeStamp),
            URLQueryItem(name: "sign", value: params.sign),
        ]
        return components.url
    }

    static func open(_ url: URL, completion: @escaping (Bool) -> Void) {
        UIApplication.shared.open(url, options: [:]) { completion($0) }
    }

    private static func string(_ any: Any?) -> String {
        if let text = any as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }
}
