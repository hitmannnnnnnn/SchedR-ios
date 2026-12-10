import Foundation

/// openurl 在企业微信工作台文档中出现；外部 iOS 唤起能力须真机验证。
enum WeComPaymentLink {
    static let paymentPage = URL(string: "http://wxykt.tiangong.edu.cn/charge-app/#/pays?id=468")!
    static var launchURL: URL {
        var components = URLComponents()
        components.scheme = "wxwork"
        components.host = "openurl"
        components.queryItems = [URLQueryItem(name: "url", value: paymentPage.absoluteString)]
        return components.url!
    }
}
