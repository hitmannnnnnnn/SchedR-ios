import Foundation

/// 天工「慧新E校」缴费平台的电费接口。
///
/// 三个坑（都是上游实测撞出来的，这里照抄结论）：
///  1. 登录端点是 `/berserker-auth/oauth/token`，不是 charge-app 那套的 `/blade-auth/xxx`；
///  2. 密码不能明文发：先 GET `/berserker-secure/keyboard` 拿「键位→字符」映射表和会话 uuid，
///     把密码每一位数字换成 `numberKeyboard[d]`，再拼成 `<mapped>$1$<uuid>`；
///  3. 业务接口的鉴权头叫 `synjones-auth: bearer <token>`，不是 `Authorization`。
///
/// 电费是四层选择 + 一次读表（`level` 是「已经选了几层」）：
///   level=0 → 校区；1 → 楼栋；2 → 楼层；3 → 房间；4 → 读数。
/// 房间必须传列表里的 `value`，手填房间号会命中另一个设备、读数恒为 0。
enum PowerAPI {

    static let baseURL = URL(string: "http://wxykt.tiangong.edu.cn")!
    /// 客户端凭据（上游硬编码在 Kotlin 里的同一个串）
    static let clientCredential =
        "Basic bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm06bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm1fc2VjcmV0"
    static let feeItem = "468"

    // MARK: - 模型

    struct Session: Equatable {
        var token: String
        var expiresIn: Int64
        var name: String
    }

    struct Node: Hashable, Identifiable {
        var name: String
        var value: String
        var id: String { value }
    }

    struct Meter: Equatable {
        /// 剩余电量，形如「137.78」
        var battery: String
        var deviceName: String
        var deviceCode: String
        var roomID: String
    }

    enum PowerError: LocalizedError, Equatable {
        case message(String)
        /// token 被别的设备顶掉，调用方用存的密码重登一次再试
        case authExpired(String)
        case badResponse(Int)
        case badPayload(String)

        var errorDescription: String? {
            switch self {
            case .message(let text), .authExpired(let text): return text
            case .badResponse(let code): return "服务器返回 HTTP \(code)"
            case .badPayload(let text): return text
            }
        }
    }

    /// 缴费平台首页（用于先登录，再进缴费页）
    ///
    /// 缴费页是平台自己的 H5 应用，鉴权走它自己的登录态，
    /// 本 App 的 token 传不过去。上游 PowerApi.payUrl() 也只是打开这个网页。
    static func homeURL() -> URL? {
        URL(string: baseURL.absoluteString + "/charge-app/#/")
    }

    // MARK: - 纯逻辑（可单测）

    /// 把密码里的数字按键盘表换掉，非数字原样保留。
    ///
    /// 注意映射出来的字符可能是反引号、反斜杠、引号——不是数字，
    /// 这是服务端「键盘混淆」的设计，不是 bug。
    static func mapPassword(_ password: String, keys: String) -> String {
        let keyChars = Array(keys)
        var result = ""
        result.reserveCapacity(password.count)
        for character in password {
            if let digit = character.wholeNumberValue, digit >= 0, digit <= 9,
               digit < keyChars.count {
                result.append(keyChars[digit])
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// 解析键盘接口返回：`{code, data:{numberKeyboard, uuid}}`
    static func parseKeyboard(_ data: Data) throws -> (keys: String, uuid: String) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PowerError.badPayload("键盘接口返回无法解析")
        }
        guard let payload = root["data"] as? [String: Any] else {
            throw PowerError.badPayload("键盘接口没有 data 字段")
        }
        let keys = (payload["numberKeyboard"] as? String) ?? ""
        let uuid = (payload["uuid"] as? String) ?? ""
        guard keys.count >= 10, !uuid.isEmpty else {
            throw PowerError.badPayload("键盘数据不完整（keys=\(keys.count)）")
        }
        return (keys, uuid)
    }

    /// 解析四层选择接口：`{map:{data:[{name,value}]}}`
    static func parseNodes(_ data: Data) throws -> [Node] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PowerError.badPayload("选择接口返回无法解析")
        }
        guard let map = root["map"] as? [String: Any],
              let array = map["data"] as? [Any] else { return [] }

        var nodes: [Node] = []
        nodes.reserveCapacity(array.count)
        for case let item as [String: Any] in array {
            let name = (item["name"] as? String) ?? ""
            let value = (item["value"] as? String) ?? ""
            if value.isEmpty { continue }
            nodes.append(Node(name: name, value: value))
        }
        return nodes
    }

    /// 解析读表接口。`code != 200` 时按语义抛错，401 单独区分以便重登。
    static func parseMeter(_ data: Data, fallbackRoom: String) throws -> Meter {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PowerError.badPayload("读表接口返回无法解析")
        }
        // 服务端有的接口把 code 给成字符串（"200"），只认 Int 会误判成失败
        let code = intValue(root["code"]) ?? 0
        if code != 200 {
            let message = (root["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (root["msg"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "查询失败（\(code)）"
            if code == 401 { throw PowerError.authExpired(message) }
            throw PowerError.message(message)
        }
        guard let map = root["map"] as? [String: Any] else {
            throw PowerError.badPayload("返回缺少 map")
        }
        let show = (map["showData"] as? [String: Any]) ?? [:]
        let detail = (map["data"] as? [String: Any]) ?? [:]

        let battery = (show["剩余电量"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        let deviceName = (show["设备名称"] as? String) ?? ""
        let deviceCode = (detail["deviceCode"] as? String)
            ?? (show["设备编号"] as? String) ?? ""
        let roomID = (detail["roomId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackRoom

        return Meter(
            battery: battery, deviceName: deviceName,
            deviceCode: deviceCode, roomID: roomID
        )
    }

    /// 同时接受 JSON 数字与数字字符串
    static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    // MARK: - 网络

    static func fetchKeyboard() async throws -> (keys: String, uuid: String) {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("berserker-secure/keyboard"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "type", value: "Standard"),
            URLQueryItem(name: "order", value: "0"),
            URLQueryItem(name: "synAccessSource", value: "h5"),
        ]
        guard let url = components?.url else {
            throw PowerError.badPayload("键盘接口 URL 拼接失败")
        }
        let data = try await send(url: url, method: "GET", headers: [:], body: nil)
        return try parseKeyboard(data)
    }

    /// 学号密码换 token，实测有效期 70 天。
    static func login(sno: String, password: String) async throws -> Session {
        let (keys, uuid) = try await fetchKeyboard()
        let mapped = mapPassword(password, keys: keys)

        let url = baseURL.appendingPathComponent("berserker-auth/oauth/token")
        let form = [
            ("username", sno),
            ("password", "\(mapped)$1$\(uuid)"),
            ("grant_type", "password"),
            ("scope", "all"),
            ("loginFrom", "h5"),
            ("logintype", "snoNew"),
            ("device_token", "h5"),
            ("synAccessSource", "h5"),
        ]
        let data = try await send(
            url: url, method: "POST",
            headers: [
                "Authorization": clientCredential,
                "Content-Type": "application/x-www-form-urlencoded",
            ],
            body: formEncoded(form)
        )

        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PowerError.badPayload("登录返回异常")
        }
        let token = (root["access_token"] as? String) ?? ""
        guard !token.isEmpty else {
            let message = (root["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (root["msg"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "登录失败"
            throw PowerError.message(message)
        }
        let expires = (root["expires_in"] as? NSNumber)?.int64Value ?? 0
        return Session(token: token, expiresIn: expires, name: (root["name"] as? String) ?? "")
    }

    /// 四层选择：level 是「已经选了几层」。
    static func nodes(
        token: String, level: Int, selections: [String: String]
    ) async throws -> [Node] {
        var form: [(String, String)] = [
            ("feeitemid", feeItem), ("type", "select"), ("level", String(level)),
        ]
        for (key, value) in selections { form.append((key, value)) }
        let data = try await thirdPartyData(token: token, form: form)
        return try parseNodes(data)
    }

    /// 读表。`room` 必须是房间列表里的 value，不是房间号文本。
    static func meter(
        token: String, campus: String, building: String, floor: String, room: String
    ) async throws -> Meter {
        let form: [(String, String)] = [
            ("feeitemid", feeItem), ("type", "IEC"), ("level", "4"),
            ("campus", campus), ("building", building), ("floor", floor), ("room", room),
        ]
        let data = try await thirdPartyData(token: token, form: form)
        return try parseMeter(data, fallbackRoom: room)
    }

    /// 缴费页地址。注意不能拼成 URL 的路径组件 —— `#` 会被百分号转义。
    static func payURL() -> URL? {
        URL(string: "http://wxykt.tiangong.edu.cn/charge-app/#/pays?id=\(feeItem)")
    }

    // MARK: - 底层

    private static func thirdPartyData(
        token: String, form: [(String, String)]
    ) async throws -> Data {
        try await send(
            url: baseURL.appendingPathComponent("charge/feeitem/getThirdData"),
            method: "POST",
            headers: [
                "synjones-auth": "bearer \(token)",
                "Content-Type": "application/x-www-form-urlencoded",
            ],
            body: formEncoded(form)
        )
    }

    /// 从错误响应体里取出给人看的那句话。
    ///
    /// 实测样例（2026-12-06，用明显错误的假凭据请求 /berserker-auth/oauth/token）：
    ///   HTTP 400 {"status":400,"message":"用户名或密码错误","code":8000,"data":null}
    /// 也就是说 **400 在这里表示业务失败，不是请求格式错**。
    static func serverMessage(in data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        for key in ["message", "msg", "error_description", "error"] {
            if let text = root[key] as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func formEncoded(_ pairs: [(String, String)]) -> String {
        pairs.map { key, value in
            let encoded = value.addingPercentEncoding(
                withAllowedCharacters: Self.formAllowed
            ) ?? value
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
    }

    private static let formAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    private static func send(
        url: URL, method: String, headers: [String: String], body: String?
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 18
        request.setValue(
            "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent"
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.httpBody = Data(body.utf8)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            // ★ 服务端对「用户名或密码错误」这类业务失败也返回 400，
            //   但响应体里有可读的 message。丢掉它只显示「HTTP 400」，
            //   用户根本分不清是密码错了还是接口坏了。
            if let detail = serverMessage(in: data) {
                throw PowerError.message(detail)
            }
            throw PowerError.badResponse(http.statusCode)
        }
        return data
    }
}
