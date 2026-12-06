import Foundation

/// 学习通「座位预约」（超星 reserve 服务）。
///
/// 认证方式：必须带学习通登录后的 Cookie（`reserve.chaoxing.com` 域）。
/// 未登录时服务端返回 `{"msg":"您当前未登录","success":false}`（真实抓包，见
/// `Tests/Fixtures/seat_not_logged_in.json`）。
enum SeatAPI {

    static let base = URL(string: "https://reserve.chaoxing.com")!
    /// 这两个 id 来自上游 `SeatRepository.kt` 的常量（天津工业大学）
    static let deptIdEnc = "28268795befd8205"
    static let seatId = "1416"
    static let seatIdEnc = "6cf15a1ad040fe21"

    enum SeatError: LocalizedError, Equatable {
        case notLoggedIn
        case message(String)
        case badPayload(String)
        case badResponse(Int)

        var errorDescription: String? {
            switch self {
            case .notLoggedIn: return "需要先在「学习通」里登录"
            case .message(let text): return text
            case .badPayload(let text): return text
            case .badResponse(let code): return "服务器返回 HTTP \(code)"
            }
        }
    }

    // MARK: - 纯逻辑

    /// 房间列表请求地址。
    static func roomsURL(day: String) -> URL? {
        var components = URLComponents(
            url: base.appendingPathComponent("data/apps/seatengine/room/list"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "cpage", value: "1"),
            URLQueryItem(name: "pageSize", value: "100"),
            URLQueryItem(name: "firstLevelName", value: ""),
            URLQueryItem(name: "secondLevelName", value: ""),
            URLQueryItem(name: "thirdLevelName", value: ""),
            URLQueryItem(name: "day", value: day),
            URLQueryItem(name: "deptIdEnc", value: deptIdEnc),
            URLQueryItem(name: "seatId", value: seatId),
        ]
        return components?.url
    }

    /// 星期键。上游用 `mon/tues/wed/thur/fri/sat/sun` —— 注意周四是 `thur` 不是 `thu`。
    static func weekdayKey(for day: String, calendar: Calendar = .current) -> String {
        let keys = ["mon", "tues", "wed", "thur", "fri", "sat", "sun"]
        guard let index = isoWeekdayIndex(day, calendar: calendar) else { return "mon" }
        return keys[index]
    }

    /// `yyyy-MM-dd` → 0=周一 … 6=周日。解析失败返回 nil。
    static func isoWeekdayIndex(_ day: String, calendar: Calendar = .current) -> Int? {
        let pieces = day.split(separator: "-")
        guard pieces.count == 3,
              let year = Int(pieces[0]), let month = Int(pieces[1]), let date = Int(pieces[2])
        else { return nil }

        // ★ 必须先做范围校验：Calendar.date(from:) 对 13 月 / 45 日这类越界值
        //   会「归一化」成别的日期而不是返回 nil，不校验就会算出错误的星期。
        guard (1...12).contains(month), (1...31).contains(date), year > 1970 else { return nil }

        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = date
        guard let parsed = calendar.date(from: components) else { return nil }

        // 归一化回来的日期必须和输入一致，否则仍然是非法日期（如 2 月 31 日）
        let check = calendar.dateComponents([.year, .month, .day], from: parsed)
        guard check.year == year, check.month == month, check.day == date else { return nil }

        // 学习通的 weekday 参数是 0=周一，与课表的 1=周一不同；
        // 走 zeroBasedMonday 以免两套约定混用
        return WeekdayIndex.zeroBasedMonday(from: parsed, calendar: calendar)
    }

    /// 解析房间列表。
    static func parseRooms(
        _ data: Data, day: String, calendar: Calendar = .current
    ) throws -> [SeatRoom] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SeatError.badPayload("座位接口返回不是 JSON")
        }

        if let success = root["success"] as? Bool, success == false {
            let message = (root["msg"] as? String) ?? ""
            if message.contains("未登录") || message.contains("登录") {
                throw SeatError.notLoggedIn
            }
            throw SeatError.message(message.isEmpty ? "座位接口返回失败" : message)
        }

        guard let payload = root["data"] as? [String: Any],
              let list = payload["seatRoomList"] as? [Any] else {
            return []
        }

        let dayKey = weekdayKey(for: day, calendar: calendar)

        var rooms: [SeatRoom] = []
        rooms.reserveCapacity(list.count)
        for case let item as [String: Any] in list {
            guard let id = stringValue(item["id"]), !id.isEmpty else { continue }

            // 房间没有单一 name 字段，是「一级 + 二级 + 三级分类」拼的
            let name = ["firstLevelName", "secondLevelName", "thirdLevelName"]
                .compactMap { key -> String? in
                    guard let text = stringValue(item[key])?.trimmingCharacters(in: .whitespaces),
                          !text.isEmpty else { return nil }
                    return text
                }
                .joined(separator: " · ")

            let special = item["seatEngineSpecialTime"] as? [String: Any]
            let start = special.flatMap { stringValue($0["\(dayKey)StartTime"]) } ?? ""
            let end = special.flatMap { stringValue($0["\(dayKey)EndTime"]) } ?? ""
            let openText = (!start.isEmpty && !end.isEmpty) ? "\(start)-\(end)" : ""

            rooms.append(
                SeatRoom(
                    id: id,
                    name: name.isEmpty ? "区域 \(id)" : name,
                    openText: openText,
                    capacity: intValue(item["capacity"]) ?? 0,
                    available: -1
                )
            )
        }
        return rooms
    }

    // MARK: - 网络

    /// 拉取某天的房间列表。需要学习通 Cookie（见 `XuexitongCookieBridge`）。
    /// 取选座页里的盐（一次性，提交时要用同一个）。
    ///
    /// 顺序照抄页面 mounted：room/info → captcha/type → risk/check → 打开 select 取盐。
    /// 少任何一步，提交会被服务端当成「页面会话对不上」回 303。
    static func prepareSession(roomID: String, day: String) async -> String? {
        _ = try? await postForm(
            url: base.appendingPathComponent("data/apps/seatengine/room/info"),
            fields: [("id", roomID), ("toDay", day), ("queryReserve", "true")],
            referer: "https://reserve.chaoxing.com/front/apps/seatengine/select?id=\(roomID)&day=\(day)&seatId=\(seatId)"
        )
        _ = try? await postForm(
            url: base.appendingPathComponent("data/apps/seat/captcha/type"),
            fields: [("appType", "2"), ("appId", seatId)],
            referer: "https://reserve.chaoxing.com/front/apps/seatengine/select?seatId=\(seatId)"
        )
        if let office = URL(string: "https://office.chaoxing.com") {
            _ = try? await postForm(
                url: office.appendingPathComponent("data/apps/seat/risk/check/config"),
                fields: [("appType", "2"), ("appId", seatId)],
                referer: "https://reserve.chaoxing.com/"
            )
        }

        let stamp = Int(Date().timeIntervalSince1970)
        let candidates = [
            "\(base.absoluteString)/front/apps/seatengine/select?id=\(roomID)&day=\(day)"
                + "&backLevel=1&seatId=\(seatId)&fidEnc=\(deptIdEnc)&wfwEngineEnc=&_t=\(stamp)",
            "\(base.absoluteString)/front/apps/seatengine/select?id=\(roomID)&day=\(day)"
                + "&backLevel=1&seatId=\(seatId)&_t=\(stamp)",
            "https://office.chaoxing.com/front/third/apps/seatengine/select?id=\(roomID)&day=\(day)"
                + "&backLevel=2&seatId=\(seatId)&fidEnc=\(deptIdEnc)&wfwEngineEnc=&_t=\(stamp)",
        ]
        for urlText in candidates {
            guard let url = URL(string: urlText) else { continue }
            guard let html = try? await getText(url: url) else { continue }
            if let salt = SeatBooking.extractSalt(html) { return salt }
        }
        return nil
    }

    /// 提交预约。`salt` 必须是 prepareSession 拿到的那一个。
    static func submitSeat(
        roomID: String, day: String, start: String, end: String,
        seatNum: String, salt: String
    ) async throws -> String {
        var fields = SeatBooking.submitParams(
            roomID: roomID, day: day, start: start, end: end, seatNum: seatNum
        )
        fields.append(("enc", SeatBooking.sign(salt: salt, params: fields)))
        let referer = "https://reserve.chaoxing.com/front/apps/seatengine/select"
            + "?id=\(roomID)&day=\(day)&seatNum=\(seatNum)&backLevel=1&seatId=\(seatId)"
        return try await postForm(
            url: base.appendingPathComponent("data/apps/seatengine/submit"),
            fields: fields,
            referer: referer
        )
    }

    /// 我的预约
    static func myReserves() async throws -> [(id: String, seatNum: String, room: String, roomID: String, status: Int)] {
        guard var components = URLComponents(
            url: base.appendingPathComponent("data/apps/seatengine/reservelist"),
            resolvingAgainstBaseURL: false
        ) else { throw SeatError.message("座位接口 URL 拼接失败") }
        components.queryItems = [
            URLQueryItem(name: "cpage", value: "1"),
            URLQueryItem(name: "pageSize", value: "20"),
            URLQueryItem(name: "type", value: "-1"),
            URLQueryItem(name: "seatId", value: seatId),
            URLQueryItem(name: "seatIdEnc", value: seatIdEnc),
            URLQueryItem(name: "showQrCode", value: "1"),
        ]
        guard let url = components.url else {
            throw SeatError.message("座位接口 URL 拼接失败")
        }
        let text = try await getText(url: url)
        guard let data = text.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let list = payload["reserveList"] as? [Any] else {
            return []
        }
        return list.compactMap { element in
            guard let item = element as? [String: Any] else { return nil }
            let id = (item["id"] as? String) ?? ""
            guard !id.isEmpty else { return nil }
            let room = ["firstLevelName", "secondLevelName", "thirdLevelName"]
                .compactMap { item[$0] as? String }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            return (
                id: id,
                seatNum: (item["seatNum"] as? String) ?? "",
                room: room,
                roomID: (item["roomId"] as? String) ?? "",
                status: (item["status"] as? NSNumber)?.intValue ?? 0
            )
        }
    }

    /// 签到 / 退座 / 取消。`action` 用真实接口名：
    /// cancel / signlongout（退座）/ signlongback（签退）
    static func seatAction(action: String, id: String) async throws -> String {
        var components = URLComponents(
            url: base.appendingPathComponent("data/apps/seatengine/\(action)"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "id", value: id)]
        guard let url = components?.url else {
            throw SeatError.message("座位接口 URL 拼接失败")
        }
        return try await getText(url: url)
    }

    // MARK: - 表单与文本请求

    private static func postForm(
        url: URL, fields: [(String, String)], referer: String
    ) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(
            "application/x-www-form-urlencoded; charset=UTF-8",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        // 少 X-Requested-With 时服务端会按「非页面请求」处理，提交恒报 303
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { key, value in
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
        request.httpBody = Data(body.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw SeatError.message("座位接口 HTTP \(status)")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func getText(url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("https://reserve.chaoxing.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw SeatError.message("座位接口 HTTP \(status)")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// 某房间在某时段已被占用的座位号。
    ///
    /// 上游 `usedSeatNums`：`data/apps/seatengine/getusedseatnums`
    /// 参数是 seatId / roomId / startTime / endTime / day，
    /// 返回里可能带 `"seatNum": 211` 形式，也可能直接给号码数组，
    /// 所以解析用「先找 seatNum，找不到再抓 1~4 位数字」的兜底（上游同款）。
    static func usedSeatNumbers(
        roomID: String, day: String, start: String, end: String
    ) async throws -> Set<String> {
        guard var components = URLComponents(
            url: base.appendingPathComponent("data/apps/seatengine/getusedseatnums"),
            resolvingAgainstBaseURL: false
        ) else {
            throw SeatError.message("座位接口 URL 拼接失败")
        }
        components.queryItems = [
            URLQueryItem(name: "seatId", value: seatId),
            URLQueryItem(name: "roomId", value: roomID),
            URLQueryItem(name: "startTime", value: start),
            URLQueryItem(name: "endTime", value: end),
            URLQueryItem(name: "day", value: day),
        ]
        guard let url = components.url else {
            throw SeatError.message("座位接口 URL 拼接失败")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(
            "application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept"
        )
        request.setValue(
            "https://reserve.chaoxing.com/front/apps/seatengine/select",
            forHTTPHeaderField: "Referer"
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw SeatError.message("查询空位失败（HTTP \(status)）")
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return parseUsedSeatNumbers(text)
    }

    /// 从返回文本里抠出已占用座位号（上游用正则，这里同样处理两种形态）
    static func parseUsedSeatNumbers(_ text: String) -> Set<String> {
        var numbers = Set<String>()
        if let regex = try? NSRegularExpression(
            pattern: #""seatNum"\s*:\s*"?([0-9]+)"?"#
        ) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                if let r = Range(match.range(at: 1), in: text) {
                    numbers.insert(String(text[r]))
                }
            }
        }
        if !numbers.isEmpty { return numbers }

        // 兜底：返回体是纯数组时直接抓数字
        if let regex = try? NSRegularExpression(pattern: #""?([0-9]{1,4})"?"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                if let r = Range(match.range(at: 1), in: text) {
                    numbers.insert(String(text[r]))
                }
            }
        }
        return numbers
    }

    static func fetchRooms(day: String, calendar: Calendar = .current) async throws -> [SeatRoom] {
        guard let url = roomsURL(day: day) else {
            throw SeatError.badPayload("房间列表 URL 拼接失败")
        }
        let cookies = XuexitongCookieBridge.currentCookies()
        guard !cookies.isEmpty else { throw SeatError.notLoggedIn }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(
            "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent"
        )
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("https://reserve.chaoxing.com/", forHTTPHeaderField: "Referer")
        request.setValue(
            XuexitongCookieBridge.cookieHeader(cookies), forHTTPHeaderField: "Cookie"
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SeatError.badResponse(http.statusCode)
        }
        return try parseRooms(data, day: day, calendar: calendar)
    }

    // MARK: - 私有

    private static func stringValue(_ any: Any?) -> String? {
        if let text = any as? String { return text }
        if let number = any as? NSNumber { return number.stringValue }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text) }
        return nil
    }
}
