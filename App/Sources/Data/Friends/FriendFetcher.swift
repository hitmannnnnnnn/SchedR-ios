import Foundation

/// 用「对方的教务账号」抓一份课表回来。
///
/// 这是没有服务器时唯一可行的「看好友课表」方式：两台手机之间没有数据通道，
/// 只能由本机拿对方的账号密码登录一次教务，把课表抓下来存本地。
///
/// **URP 需要图形验证码**：第一次调用会因为没带验证码抛 `NEED_CAPTCHA`，
/// 调用方要先 `fetchCaptcha` 取图给用户输入，再用 `captcha` 重试。
///
/// ⚠️ 会话是按「教务地址」共用的（Python 侧 `_SESSIONS[base]`），
/// 所以用对方账号登录会顶掉本机自己的会话。这里用完立刻 `reset_session`，
/// 不留对方的登录态在内存里；代价是下次同步自己课表要重新输验证码。
enum FriendFetcher {

    enum FetchError: LocalizedError, Equatable {
        case needsCaptcha
        case badCredentials
        case emptySchedule
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .needsCaptcha:
                return "对方学校登录需要图形验证码，请先输入图中验证码再重试"
            case .badCredentials: return "账号或密码不对"
            case .emptySchedule: return "登录成功，但这学期没有抓到课程"
            case .failed(let text): return text.isEmpty ? "抓取失败，检查网络或教务是否可访问" : text
            }
        }
    }

    static func fetch(
        baseUrl: String,
        account: String,
        password: String,
        code: String = "",
        nickname: String = "",
        captcha: String = "",
        bridge: PyBridge = .shared,
        now: Date = Date()
    ) throws -> Friend {
        // 会话目录必须显式注入：urp_bridge 的 cookie 位置是模块级状态，
        // 不配置就会沿用上一次调用留下的值。
        _ = try? bridge.call("urp_bridge", "configure", [
            .string(AppPaths.ensure(AppPaths.pythonCookies).path),
        ])

        defer {
            // 别把「对方的登录态」留在内存里：下一个人（或我自己）接着用时
            // 会莫名其妙拿到上一个账号的会话。
            _ = try? bridge.call("schedule_bridge", "urp_reset", [.string(baseUrl)])
        }

        let raw: String
        do {
            // year / term 传 0：让教务自己决定当前学期；want_term_start=false
            raw = try bridge.call("schedule_bridge", "fetch_schedule", [
                .string(account), .string(password), .int(0), .int(0),
                .bool(false), .string(baseUrl), .string(captcha),
            ])
        } catch {
            throw mapError(error)
        }

        guard let root = jsonObject(raw) else {
            throw FetchError.failed("教务返回的不是 JSON")
        }

        let courses = parseCourses(root)
        guard !courses.isEmpty else { throw FetchError.emptySchedule }

        let periods = parseSections(root)

        // 密码要加密后才存。加密失败（Keychain 不可用）时必须**明确报错**，
        // 不能 `(try? ...) ?? ""` 存成空串 —— 那样「刷新这个好友的课表」
        // 时没有密码可用，只会报「需要重新验证」，用户根本不知道
        // 是当初加密就失败了，而且这个空串会一直留在本地。
        let passwordEnc: String
        do {
            passwordEnc = try Crypto.encrypt(password)
        } catch {
            throw FetchError.failed(
                "无法在本机加密保存密码（Keychain 不可用）：\(error.localizedDescription)"
            )
        }

        var friend = Friend(
            id: UUID().uuidString,
            code: code.trimmingCharacters(in: .whitespaces).uppercased(),
            nickname: nickname.trimmingCharacters(in: .whitespaces),
            baseUrl: baseUrl,
            account: account,
            passwordEnc: passwordEnc,
            cachedAt: Int64(now.timeIntervalSince1970 * 1000),
            xnm: intValue(root["year"]) ?? 0,
            term: intValue(root["term"]) ?? 1,
            student: StudentInfo(
                name: stringValue(root["username"]),
                studentId: account,
                className: stringValue(root["class_name"])
            ),
            courses: courses,
            periodTimes: periods
        )
        if friend.nickname.isEmpty { friend.nickname = account }
        return friend
    }

    // MARK: - 验证码

    /// 取一张对方学校的登录验证码（JPEG 字节）。失败返回 nil。
    ///
    /// 用的就是本机自己的取图接口 —— 同一个教务地址、同一套会话，
    /// 所以拿到的是「当前这次登录」的验证码。
    static func fetchCaptcha(baseUrl: String, bridge: PyBridge = .shared) -> Data? {
        do {
            try bridge.start()
            _ = try? bridge.call("urp_bridge", "configure", [
                .string(AppPaths.ensure(AppPaths.pythonCookies).path),
            ])
            return try bridge.callBytes("schedule_bridge", "urp_captcha", [.string(baseUrl)])
        } catch {
            return nil
        }
    }

    /// 「换一张」：重置会话，避免验证码与会话错配。
    static func resetCaptcha(baseUrl: String, bridge: PyBridge = .shared) {
        _ = try? bridge.call("schedule_bridge", "urp_reset", [.string(baseUrl)])
    }

    // MARK: - 解析（internal 供测试）

    /// `"1-2"` / `"3"` / `"10-13"` / `"1—2"` → (start, end)。
    ///
    /// 与 `ScheduleRepository.parseSection` 的差异：这里**不做大小归一化**，
    /// 上游就是原样取前两段（"4-2" 会得到 (4,2)）。两边各自保持原样，
    /// 因为好友课表走的是另一条解析路径。
    static func parseSection(_ raw: String) -> (Int, Int) {
        let separators = CharacterSet(charactersIn: "-—~")
        let pieces = raw
            .components(separatedBy: separators)
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }

        if pieces.isEmpty { return (1, 1) }
        if pieces.count == 1 { return (pieces[0], pieces[0]) }
        return (pieces[0], pieces[1])
    }

    static func parseCourses(_ root: [String: Any]) -> [CourseBlock] {
        let items = (root["courses"] as? [Any]) ?? []
        var blocks: [CourseBlock] = []
        blocks.reserveCapacity(items.count)

        for case let item as [String: Any] in items {
            let name = stringValue(item["course"])
            if name.isEmpty { continue }

            let day = intValue(item["week_day"]) ?? -1
            guard (1...7).contains(day) else { continue }

            let weeks = ((item["weeks_arr"] as? [Any]) ?? [])
                .compactMap { intValue($0) }
                .filter { $0 > 0 }
            if weeks.isEmpty { continue }

            let section = stringValue(item["section"])
            let (start, end) = parseSection(section.isEmpty ? "1" : section)

            blocks.append(
                CourseBlock(
                    name: name,
                    place: stringValue(item["place"]),
                    teacher: stringValue(item["teacher"]),
                    campus: stringValue(item["campus"]),
                    dayOfWeek: day,
                    startPeriod: start,
                    endPeriod: end,
                    weeks: weeks,
                    weeksText: stringValue(item["weeks_text"]),
                    isOneOff: boolValue(item["is_one_off"])
                )
            )
        }
        return blocks.mergeContiguousCourses()
    }

    /// `sections: [{period, start:"HH:mm", end:"HH:mm"}]`
    static func parseSections(_ root: [String: Any]) -> [PeriodTime] {
        let items = (root["sections"] as? [Any]) ?? []
        var periods: [PeriodTime] = []
        for case let item as [String: Any] in items {
            let startParts = stringValue(item["start"]).split(separator: ":")
            let endParts = stringValue(item["end"]).split(separator: ":")
            guard startParts.count == 2, endParts.count == 2,
                  let startHour = Int(startParts[0]), let startMinute = Int(startParts[1]),
                  let endHour = Int(endParts[0]), let endMinute = Int(endParts[1]),
                  let period = intValue(item["period"])
            else { continue }
            periods.append(
                PeriodTime(
                    period: period,
                    startHour: startHour, startMinute: startMinute,
                    endHour: endHour, endMinute: endMinute
                )
            )
        }
        return periods.sorted { $0.period < $1.period }
    }

    // MARK: - 私有

    private static func mapError(_ error: Error) -> FetchError {
        if let bridgeError = error as? PyBridgeError, bridgeError.isNeedCaptcha {
            return .needsCaptcha
        }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if text.contains("NEED_CAPTCHA") { return .needsCaptcha }
        if text.contains("账号") || text.contains("密码") { return .badCredentials }
        return .failed(text)
    }

    private static func jsonObject(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func stringValue(_ any: Any?) -> String {
        if let text = any as? String { return text }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text) }
        return nil
    }

    private static func boolValue(_ any: Any?) -> Bool {
        if let number = any as? NSNumber { return number.boolValue }
        if let text = any as? String { return text == "true" || text == "1" }
        return false
    }
}
