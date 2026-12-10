import Foundation

/// openurl 在企业微信工作台文档中出现；外部 iOS 唤起能力须真机验证。
enum WeComPaymentLink {
    static let paymentPage = URL(string: "http://wxykt.tiangong.edu.cn/charge-app/#/pays?id=468")!
    static var launchURL: URL {
        var components = URLComponents()
        components.scheme = "wxwork"
        components.host = "openurl"
        // 与文档 encodeURIComponent 示例一致：完整编码嵌套网址，不能保留 : / ? =。
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = paymentPage.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed)!
        components.percentEncodedQuery = "url=" + encoded
        return components.url!
    }
}
