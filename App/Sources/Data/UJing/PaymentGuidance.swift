import Foundation

/// 关于「在第三方 App 里完成支付」的结论文案。
///
/// 这些结论来自真实测试，不是猜测：
///
///  · 支付宝：`payment/arguments?channel=alipay` 返回的是
///    `alipay.trade.app.pay` 的 orderInfo（已百分号编码，空格为 `+`）。
///    用 `alipays://platformapi/startapp?appId=20000067&url=` 唤起时，
///    实测多次都是白屏（多种编码形态都试过）。
///
///  · 微信：同一接口 `channel=wechatPay` 能拿到 appid/partnerid/prepayid 等参数，
///    `weixin://app/<appid>/pay/?…` 也能把微信拉起来，
///    但微信提示「**商户支付下单id非法**」—— 说明这组 prepayid 是为
///    U净自己的 App/小程序签发的，与我们的 Bundle ID 不匹配。
///
/// 结论：两条 App 支付通道都需要「开放平台应用登记 + 与商户绑定」，
/// 自签名安装的第三方 App 做不到。所以这里如实说明，并指引用户到官方渠道付款，
/// 而不是留一个点了没反应的按钮。
enum PaymentGuidance {

    static let shortHint = "支付需要到 U净 官方渠道完成"

    static let detail = """
    iOS 第三方 App 无法完成 U净 的支付：
    · 支付宝返回的是需要「开放平台应用登记」的 App 支付参数，唤起后收银台白屏；
    · 微信能拉起，但确认提示「商户支付下单id非法」—— 那组参数是为官方 App/小程序签发的。
    订单本身是有效的：请到 U净 官方 App / 小程序（或机器上的取水/洗衣流程）完成付款。
    """

    /// 微信失败时的针对性说明
    static let wechatMismatch = """
    微信提示「商户支付下单id非法」＝ 这组支付参数属于 U净 官方小程序，
    与本 App 的 Bundle ID 不匹配，微信侧会拒绝。这不是本 App 能绕过的限制。
    请在微信里打开 U净 小程序完成付款。
    """
}
