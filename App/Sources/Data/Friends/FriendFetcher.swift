import Foundation

/// 用「对方的教务账号」抓一份课表回来。
///
/// 这是没有服务器时唯一可行的「看好友课表」方式：两台手机之间没有数据通道，
/// 只能由本机拿对方的账号密码登录一次教务，把课表抓下来存本地。
///
/// ⚠️ **在当前这个只支持天津工业大学（URP）的版本里，这条路径其实走不通**：
/// URP 登录必须输入图形验证码，而这里只有账号密码，Python 侧会抛 `NEED_CAPTCHA`。
/// （原 App 作者所在的梧州金智后端免验证码，那时这个功能是能用的。）
/// 现在保留抓取框架与明确的错误提示，不再假装它能成功。
enum FriendFetcher {

    enum FetchError: LocalizedError, Equatable {
        case needsCaptcha
        case badCredentials
        case emptySchedule
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .needsCaptcha: return "这所学校登录需要图形验证码，好友课表暂时抓不了"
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
        bridge: PyBridge = .shared,
        now: Date = Date()
    ) throws -> Friend {
        // 会话目录必须显式注入：urp_bridge 的 cookie 位置是模块级状态，
        // 不配置就会沿用上一次调用留下的值。
        _ = try? bridge.call("urp_bridge", "configure", [
            .string(AppPaths.ensure(AppPaths.pythonCookies).path),
        ])

        let raw: String
        do {
            // year / term 传 0：让教务自己决定当前学期；want_term_start=false
            raw = try bridge.call("schedule_bridge", "fetch_schedule", [
                .string(account), .string(password), .int(0), .int(0),
                .bool(false), .string(baseUrl), .string(""),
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
        var friend = Friend(
            id: UUID().uuidString,
            code: code.trimmingCharacters(in: .whitespaces).uppercased(),
            nickname: nickname.trimmingCharacters(in: .whitespaces),
            baseUrl: baseUrl,
            account: account,
            passwordEnc: (try? Crypto.encrypt(password)) ?? "",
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
