import Foundation
import CryptoKit

private final class ExpressRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // 不把显式登录头或查询内容带到其他主机，也不允许HTTPS降级。
        completionHandler(request.url?.scheme == "https" && request.url?.host == task.originalRequest?.url?.host ? request : nil)
    }
}

/// 请求/字段移植依据见docs/EXPRESS.md。各平台独立临时会话，不复用教务或其他业务Cookie。
actor ExpressClient {
    let platform: ExpressPlatform
    private let session: URLSession
    private let signatureProvider: @MainActor @Sendable () async throws -> String
    private let userAgent: String

    init(platform: ExpressPlatform, cookies: [ExpressCookie], signatureProvider: @escaping @MainActor @Sendable () async throws -> String = { throw ExpressFailure.message("拼多多校验引擎不可用") }) {
        self.platform = platform; self.signatureProvider = signatureProvider
        self.userAgent = ExpressCredentials.userAgent(platform)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        config.httpCookieAcceptPolicy = .always
        for item in cookies where platform.accepts(domain: item.domain) && item.isValid {
            if let cookie = item.cookie { config.httpCookieStorage?.setCookie(cookie) }
        }
        self.session = URLSession(configuration: config, delegate: ExpressRedirectDelegate(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func request(_ url: URL, body: Data? = nil, headers: [String: String] = [:]) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.httpBody = body
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        // 使用用户刚刚登录的本机WebKit实际UA，不使用上游模拟微信的固定UA。
        if !userAgent.isEmpty { req.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        for (key, value) in headers { req.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ExpressFailure.message("平台未返回HTTP响应") }
        guard (200..<300).contains(http.statusCode) else {
            let failure = try? ExpressParser.object(data)
            let code = ExpressParser.text(failure?["error_code"] ?? failure?["errorCode"])
            let message = ExpressParser.text(failure?["error_msg"] ?? failure?["errorMessage"])
            throw ExpressFailure.message("\(platform.title)：HTTP \(http.statusCode) \(code) \(message)")
        }
        if platform == .jd, let array = try JSONSerialization.jsonObject(with: data) as? [Any] {
            // 京东上游按任意JSON层级提取identityCode，保留数组响应的原始层级。
            return ["responseArray": array]
        }
        let object = try ExpressParser.object(data)
        return object
    }

    private func currentCookies() -> [HTTPCookie] { session.configuration.httpCookieStorage?.cookies ?? [] }
    func persist() throws {
        let updated = currentCookies().filter { platform.accepts(domain: $0.domain) }.map(ExpressCookie.init)
        if !updated.isEmpty { try ExpressCredentials.save(updated, platform: platform) }
    }

    private func mtop(_ api: String, data: [String: Any]) async throws -> [String: Any] {
        let json = String(data: try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys, .withoutEscapingSlashes]), encoding: .utf8)!
        for attempt in 0..<2 {
            let token = currentCookies().first { $0.name == "_m_h5_tk" }?.value.components(separatedBy: "_").first ?? ""
            let timestamp = String(Int64(Date().timeIntervalSince1970 * 1000))
            var url = URLComponents(string: "https://h5api.m.taobao.com/h5/\(api.lowercased())/1.0/")!
            let values = ["jsv": "2.6.1", "appKey": "12574478", "t": timestamp,
                          "sign": Self.md5("\(token)&\(timestamp)&12574478&\(json)"), "api": api, "v": "1.0",
                          "needLogin": "true", "type": "originaljson", "dataType": "json", "data": json]
            url.queryItems = values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            let object = try await request(url.url!, headers: ["Referer": "https://pages-fast.m.taobao.com/"])
            guard let ret = (object["ret"] as? [String])?.first else { throw ExpressFailure.message("淘宝响应缺少状态码") }
            if ret.hasPrefix("SUCCESS") { return object }
            if attempt == 0 && (ret.contains("TOKEN_EMPTY") || ret.contains("TOKEN_EXPIRED") || ret.contains("TOKEN_EXOIRED")) { continue }
            throw ExpressFailure.message("淘宝：\(ret)")
        }
        throw ExpressFailure.message("淘宝登录态已失效，请重新登录")
    }

    private func pdd(_ api: String, data: [String: Any]) async throws -> [String: Any] {
        let antiContent = try await signatureProvider()
        guard !antiContent.isEmpty else { throw ExpressFailure.message("拼多多未生成请求校验参数") }
        guard let token = currentCookies().first(where: { $0.name == "PDDAccessToken" })?.value else { throw ExpressFailure.message("请重新登录拼多多") }
        let object = try await request(URL(string: "https://mobile.yangkeduo.com/proxy/api/api/express_trackbox/\(api)")!,
                                       body: JSONSerialization.data(withJSONObject: data),
                                       headers: ["accesstoken": token, "anti-content": antiContent])
        let code = ExpressParser.text(object["error_code"])
        if !code.isEmpty && code != "0" { throw ExpressFailure.message("拼多多：\(code) \(ExpressParser.text(object["error_msg"]))") }
        return object
    }

    private func sf(_ api: String) async throws -> [String: Any] {
        let time = String(Int64(Date().timeIntervalSince1970 * 1000))
        // 上游公开网页协议常量，非用户密钥；不移植伪装微信客户端的UA。
        let signature = Self.md5("token=wwesldfs29aniversaryvdld29&timestamp=\(time)&sysCode=MCS-MIMP-CORE")
        let object = try await request(URL(string: "https://mcs-mimp-web.sf-express.com/mcs-mimp/commonPost/~memberManage~studentService~\(api)")!,
                                      body: Data("{}".utf8), headers: ["timestamp": time, "signature": signature,
                                       "sysCode": "MCS-MIMP-CORE", "channel": "weixin", "platform": "OTHER",
                                       "Origin": "https://mcs-mimp-web.sf-express.com",
                                       "Referer": "https://mcs-mimp-web.sf-express.com/origin/a/mimp-member-right/campusZoneId"])
        guard object["success"] as? Bool == true else {
            let code = ExpressParser.text(object["errorCode"])
            let message = ExpressParser.text(object["errorMessage"] ?? object["message"])
            throw ExpressFailure.message("顺丰：\(code) \(message.isEmpty ? "平台拒绝查询，请重新登录" : message)")
        }
        return object
    }

    func identity() async throws -> String {
        let object: [String: Any]
        switch platform {
        case .taobao:
            object = try await mtop("mtop.cainiao.pickup.identity.getIdentityMessage", data: ["stationType": "XN", "source": "ST_SCAN", "traceId": UUID().uuidString])
        case .pdd: object = try await pdd("generate_identification_code", data: ["entry_source": "WX"])
        case .sf: object = try await sf("createIdentityCode")
        case .jd:
            let all = currentCookies()
            guard let key = all.first(where: { $0.name == "pt_key" })?.value,
                  let pin = all.first(where: { $0.name == "pin" || $0.name == "pt_pin" })?.value else { throw ExpressFailure.message("请重新登录京东") }
            object = try await request(URL(string: "https://lop-proxy.jd.com/generateIdentityCode")!,
                                       body: Data("[{\"source\":\"ConvenientH5\",\"jdPin\":-1}]".utf8), headers: [
                                        "Cookie": "pt_key=\(key); pin=\(pin);", "ClientInfo": "{\"client\":\"m\"}",
                                        "AppParams": "{\"appid\":\"2410\",\"ticket_type\":\"m\"}", "LOP-DN": "convenient-h5.jd.com"])
        }
        let code = try ExpressParser.identity(object, platform: platform)
        try persist()
        return code
    }

    func parcels() async throws -> [ExpressParcel] {
        switch platform {
        case .jd: throw ExpressFailure.message("上游尚未实现京东包裹查询")
        case .sf: return try ExpressParser.sfParcels(await sf("queryStudentWaittingWaybill"))
        case .taobao:
            var result: [ExpressParcel] = []
            for page in 1...100 {
                let object = try await mtop("mtop.cainiao.pickup.search.queryMultiStationPackages", data: ["stationType": "XY", "pageNo": page, "pageSize": 10])
                let list = try ExpressParser.taobaoParcels(object)
                if list.isEmpty { return result }
                let merged = ExpressParser.merge(result, list)
                guard merged.count > result.count else { throw ExpressFailure.message("菜鸟分页重复，未交付不完整结果") }
                result = merged
                if list.count < 10 { return result }
            }
            throw ExpressFailure.message("菜鸟包裹超过分页上限，未交付不完整结果")
        case .pdd:
            var result: [ExpressParcel] = []
            var finished = false
            for page in 0..<100 {
                let object = try await pdd("list", data: ["offset": page * 20, "count": 20, "channel": "express", "entry_source": "assistant_search", "status_type": 0, "query_type": 0])
                let (list, count) = try ExpressParser.pddAssistant(object)
                let merged = ExpressParser.merge(result, list)
                if count == 20 && page > 0 && merged.count == result.count { throw ExpressFailure.message("拼多多分页重复，未交付不完整结果") }
                result = merged
                if count < 20 { finished = true; break }
                try await Task.sleep(for: .seconds(2))
            }
            guard finished else { throw ExpressFailure.message("拼多多包裹超过分页上限") }
            try await Task.sleep(for: .milliseconds(800))
            let station = try await pdd("station/package", data: ["entry_source": "WX"])
            return ExpressParser.merge(result, try ExpressParser.pddStation(station))
        }
    }
}
