import Foundation
import Security

enum ExpressPlatform: String, CaseIterable, Identifiable, Codable {
    case taobao, pdd, jd, sf
    var id: String { rawValue }
    var title: String {
        switch self { case .taobao: return "淘宝／菜鸟"; case .pdd: return "拼多多"; case .jd: return "京东"; case .sf: return "顺丰" }
    }
    var shortTitle: String {
        switch self { case .taobao: return "淘宝"; case .pdd: return "拼多多"; case .jd: return "京东"; case .sf: return "顺丰" }
    }
    var loginURL: URL {
        switch self {
        case .taobao: return URL(string: "https://login.m.taobao.com/login.htm")!
        case .pdd: return URL(string: "https://mobile.yangkeduo.com/login.html")!
        case .jd: return URL(string: "https://plogin.m.jd.com/login/login")!
        case .sf: return URL(string: "https://mcs-mimp-web.sf-express.com/login")!
        }
    }
    func accepts(domain: String) -> Bool {
        let host = domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let roots: [String]
        switch self {
        case .taobao: roots = ["taobao.com"]
        case .pdd: roots = ["yangkeduo.com", "pinduoduo.com"]
        case .jd: roots = ["jd.com"]
        case .sf: roots = ["mcs-mimp-web.sf-express.com"]
        }
        return roots.contains { host == $0 || host.hasSuffix("." + $0) }
    }
    func hasCredential(_ cookies: [ExpressCookie]) -> Bool {
        let names = Set(cookies.filter { accepts(domain: $0.domain) && $0.isValid }.map(\.name))
        switch self {
        case .taobao: return names.isSuperset(of: ["cookie2", "unb"])
        case .pdd: return names.contains("PDDAccessToken")
        case .jd: return names.contains("pt_key") && (names.contains("pin") || names.contains("pt_pin"))
        case .sf: return !names.isDisjoint(with: ["sessionId", "JSESSIONID", "_login_user_id_"])
        }
    }
}

enum ExpressRefreshPolicy {
    static let interval: TimeInterval = 60
    static func isFresh(_ updated: Date?, now: Date) -> Bool {
        guard let updated else { return false }
        let age = now.timeIntervalSince(updated)
        return age >= 0 && age < interval
    }
    static func shouldRefresh(nextAttempt: Date?, now: Date, busy: Bool, active: Bool) -> Bool {
        guard active && !busy else { return false }
        guard let nextAttempt else { return true }
        return now >= nextAttempt || nextAttempt.timeIntervalSince(now) > interval
    }
}

struct ExpressCookie: Codable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let secure: Bool
    let expires: Date?
    var isValid: Bool { !value.isEmpty && (expires == nil || expires! > Date()) }
    init(_ cookie: HTTPCookie) {
        name = cookie.name; value = cookie.value; domain = cookie.domain
        path = cookie.path; secure = cookie.isSecure; expires = cookie.expiresDate
    }
    var cookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
        if secure { properties[.secure] = "TRUE" }
        if let expires { properties[.expires] = expires }
        return HTTPCookie(properties: properties)
    }
}

/// 快递登录态独立存入Keychain，不进入JSON备份及诊断日志。
enum ExpressCredentials {
    private static let service = "com.schedr.express"
    private struct Session: Codable {
        var cookies: [ExpressCookie]
        var userAgent: String
    }
    private static func query(_ platform: ExpressPlatform) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: platform.rawValue]
    }
    private static func session(_ platform: ExpressPlatform) -> Session? {
        var q = query(platform); q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        if let record = try? JSONDecoder().decode(Session.self, from: data) { return record }
        // 兼容开发版数组格式；缺UA不伪造客户端。
        guard let cookies = try? JSONDecoder().decode([ExpressCookie].self, from: data) else { return nil }
        return Session(cookies: cookies, userAgent: "")
    }
    static func load(_ platform: ExpressPlatform) -> [ExpressCookie] {
        (session(platform)?.cookies ?? []).filter { platform.accepts(domain: $0.domain) && $0.isValid }
    }
    static func userAgent(_ platform: ExpressPlatform) -> String { session(platform)?.userAgent ?? "" }
    static func save(_ cookies: [ExpressCookie], platform: ExpressPlatform, userAgent: String? = nil) throws {
        let record = Session(cookies: cookies.filter { platform.accepts(domain: $0.domain) && $0.isValid },
                             userAgent: userAgent ?? self.userAgent(platform))
        let data = try JSONEncoder().encode(record)
        let q = query(platform)
        var status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = q; add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ExpressFailure.message("无法保存登录态（\(status)）") }
    }
    static func clear(_ platform: ExpressPlatform) { SecItemDelete(query(platform) as CFDictionary) }
}

struct ExpressParcel: Identifiable, Equatable {
    let id: String
    var station: String
    var number: String
    var pickupCode: String
    var summary: String
}

enum ExpressFailure: Error, LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

/// 只解析上游已实现的结构；缺字段不冒充空列表。
enum ExpressParser {
    static func object(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExpressFailure.message("平台返回的JSON结构异常")
        }
        return value
    }
    static func text(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }
    static func identity(_ object: [String: Any], platform: ExpressPlatform) throws -> String {
        let code: String
        switch platform {
        case .taobao: code = text(((object["data"] as? [String: Any])?["data"] as? [String: Any])?["identityCode"])
        case .pdd: code = text((object["result"] as? [String: Any])?["identification_code"])
        case .sf: code = text(object["obj"])
        case .jd: code = findIdentity(object) ?? ""
        }
        guard !code.isEmpty, code.utf8.count <= 512 else { throw ExpressFailure.message("身份码响应缺少有效码值") }
        return code
    }
    private static func findIdentity(_ value: Any) -> String? {
        if let obj = value as? [String: Any] {
            if let code = obj["identityCode"] as? String, !code.isEmpty { return code }
            for child in obj.values { if let code = findIdentity(child) { return code } }
        } else if let list = value as? [Any] {
            for child in list { if let code = findIdentity(child) { return code } }
        }
        return nil
    }
    static func taobaoParcels(_ object: [String: Any]) throws -> [ExpressParcel] {
        guard let outer = object["data"] as? [String: Any], let data = outer["data"] as? [String: Any],
              let stations = data["stationPackageAssembleList"] as? [[String: Any]] else {
            throw ExpressFailure.message("菜鸟包裹结构变化，未返回可识别的站点列表")
        }
        var result: [ExpressParcel] = []
        for station in stations {
            guard let meta = station["stationMessageDTO"] as? [String: Any],
                  let groups = station["groupList"] as? [[String: Any]] else { throw ExpressFailure.message("菜鸟站点结构异常") }
            for group in groups {
                guard let packages = group["certainPickupWaybillList"] as? [[String: Any]] else { throw ExpressFailure.message("菜鸟包裹分组结构异常") }
                for package in packages {
                    let no = text(package["waybillNo"])
                    guard !no.isEmpty else { throw ExpressFailure.message("菜鸟包裹缺少运单号") }
                    result.append(ExpressParcel(id: no, station: text(meta["stationName"]), number: no,
                                                pickupCode: text(package["pickupCode"]), summary: text(package["upCpCode"])))
                }
            }
        }
        return result
    }
    static func pddAssistant(_ object: [String: Any]) throws -> ([ExpressParcel], Int) {
        guard let data = object["result"] as? [String: Any], let list = data["track_info_list"] as? [[String: Any]] else {
            throw ExpressFailure.message("拼多多快递助手未返回可识别列表")
        }
        let parcels = list.compactMap { item -> ExpressParcel? in
            let no = text(item["tracking_number"])
            // 上游说明待发货记录尚无运单号，不作为可取包裹。
            guard !no.isEmpty else { return nil }
            return ExpressParcel(id: no, station: text(item["status_type_desc"]), number: no,
                                 pickupCode: text(item["pick_code"]), summary: text(item["goods_name"]))
        }
        return (parcels, list.count)
    }
    static func pddStation(_ object: [String: Any]) throws -> [ExpressParcel] {
        guard let data = object["result"] as? [String: Any], let stations = data["combine_list"] as? [[String: Any]] else {
            throw ExpressFailure.message("多多驿站未返回可识别列表")
        }
        var result: [ExpressParcel] = []
        for station in stations {
            guard let list = station["combine_track_list"] as? [[String: Any]] else { throw ExpressFailure.message("多多驿站包裹结构异常") }
            for item in list {
                let no = text(item["tracking_number"])
                guard !no.isEmpty else { throw ExpressFailure.message("多多驿站包裹缺少运单号") }
                result.append(ExpressParcel(id: no, station: text(station["company_name"]), number: no,
                                            pickupCode: text(item["pick_code"]), summary: text(item["shipping_name"])))
            }
        }
        return result
    }
    static func sfParcels(_ object: [String: Any]) throws -> [ExpressParcel] {
        guard let list = object["obj"] as? [[String: Any]] else { throw ExpressFailure.message("顺丰未返回可识别包裹列表") }
        return try list.map { item in
            let station = text(item["storeName"]), code = text(item["pickUpCode"]), kind = text(item["waitingPickType"])
            guard !station.isEmpty || !code.isEmpty else { throw ExpressFailure.message("顺丰包裹缺少可识别内容") }
            return ExpressParcel(id: "\(station)|\(code)|\(kind)", station: station, number: "", pickupCode: code, summary: kind == "1" ? "丰巢柜" : "")
        }
    }
    static func merge(_ first: [ExpressParcel], _ second: [ExpressParcel]) -> [ExpressParcel] {
        var result = first
        for parcel in second {
            if let index = result.firstIndex(where: { $0.id == parcel.id }) {
                if result[index].pickupCode.isEmpty { result[index].pickupCode = parcel.pickupCode }
                if !parcel.station.isEmpty { result[index].station = parcel.station }
                if result[index].summary.isEmpty { result[index].summary = parcel.summary }
            } else { result.append(parcel) }
        }
        return result
    }
}
