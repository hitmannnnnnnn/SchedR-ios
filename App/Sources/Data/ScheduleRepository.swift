import Foundation

/// 课表仓库：通过 PyBridge 调用 Python 完成「登录 → 拉取课表」，解析后写入本地缓存。
///
/// 当前适配 URP 教务系统（urpSoft），登录需要图形验证码：
/// 首次调用会以 `needsCaptcha` 结束，由 UI 取图、用户输入后再带 captcha 重试。
///
/// - Note: 所有方法都是同步阻塞的（PyBridge 内部串行队列 + 网络），
///   调用方负责放到后台线程，例如 `Task.detached { repo.sync() }`。
final class ScheduleRepository: @unchecked Sendable {

    enum SyncOutcome: Equatable {
        case success(CachedSchedule)
        case failure(String)
        /// 教务系统需要验证码：UI 取图并让用户输入后带 captcha 重试
        case needsCaptcha
    }

    private let settings: SettingsStore
    private let cache: ScheduleCache
    private let changes: CourseChangeStore
    private let bridge: PyBridge
    private let fetchLock = NSLock()

    init(
        settings: SettingsStore = SettingsStore(),
        cache: ScheduleCache = ScheduleCache(),
        changes: CourseChangeStore = CourseChangeStore(),
        bridge: PyBridge = .shared
    ) {
        self.settings = settings
        self.cache = cache
        self.changes = changes
        self.bridge = bridge
    }

    // MARK: - 同步

    /// 同步课表。
    /// - Parameters:
    ///   - requested: 指定学期；nil 表示按校历自动推算
    ///   - captcha: 验证码；nil/空表示第一次尝试（会以 needsCaptcha 结束）
    ///   - onLog: 阶段性进度日志，供登录后的进度页展示
    func sync(
        requested: TermSpec? = nil,
        captcha: String? = nil,
        onLog: (String) -> Void = { _ in }
    ) -> SyncOutcome {
        let s = settings.current
        guard !s.account.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .failure("尚未绑定账号")
        }
        guard let password = Crypto.decryptOrNil(s.passwordEnc) else {
            return .failure("本地密码解密失败，请重新登录")
        }

        onLog("启动获取引擎…")
        do {
            try bridge.start()
        } catch {
            return .failure("Python 运行时启动失败：\(error.localizedDescription)")
        }

        // 梧州金智：无验证码，且课表接口不走学期参数
        if backendOf(s.baseUrl) == "wzzy" {
            return syncWzzy(onLog: onLog)
        }

        // Saved lastXnm is the last *successful* semester, not the current one.
        // A stale value must never redirect automatic sync to a previous semester.
        let calendarTerm = TermCalculator.autoTerm()
        let cachedTerm = cache.load().flatMap { schedule -> TermSpec? in
            schedule.courses.isEmpty ? nil : TermSpec(xnm: schedule.xnm, term: schedule.term)
        }
        let automaticTerm = TermCalculator.automaticTarget(cal: calendarTerm, cached: cachedTerm)
        let target: TermSpec
        if let requested {
            target = requested
        } else {
            target = automaticTerm
            onLog("当前目标为 \(automaticTerm.xnm)-\(automaticTerm.xnm + 1) 学年第 \(automaticTerm.term) 学期")
        }

        // An empty/unavailable current term is a failure. Falling back and committing an
        // older term used to replace the only cache and make the current semester blank.
        var lastError = ""
        let wantTermStart = requested == nil && target == automaticTerm
        onLog("获取 \(target.xnm)-\(target.xnm + 1) 学年第 \(target.term) 学期课表…")

        do {
            let raw: String = try withFetchLock {
                try bridge.call("schedule_bridge", "fetch_schedule", [
                    .string(s.account),
                    .string(password),
                    .int(target.xnm),
                    .int(target.term),
                    .bool(wantTermStart),
                    .string(s.baseUrl),
                    .string(captcha ?? ""),
                ])
            }

            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw RepositoryError.message("教务系统返回了空课表")
            }
            onLog("解析课程数据…")
            guard let schedule = Self.parseBridgeJSON(raw, account: s.account, term: target) else {
                throw RepositoryError.message("课表解析失败")
            }
            guard !schedule.courses.isEmpty else {
                throw RepositoryError.message("该学期暂无课表数据，已保留上次成功获取的课程")
            }

            // 校历开学日期：仅自动模式 + 尚未手动设置过时自动填入「第一周的第一天」
            if wantTermStart, let day = Self.termStartEpochDay(from: raw), !s.hasTermStart(for: target) {
                settings.setTermStartEpochDay(day, term: target)
                onLog("从校历自动填入开学日期")
            }

            onLog("检测课程异动并写入缓存…")
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let oldCached = cache.load(term: target)
            var detected: [CourseChange] = []
            if let oldCached,
               oldCached.xnm == schedule.xnm,
               oldCached.term == schedule.term,
               !oldCached.courses.isEmpty {
                detected = Self.diffSchedule(old: oldCached, new: schedule, now: now)
            }

            var toSave = schedule
            toSave.baseUrl = s.baseUrl
            let isLatest = cache.save(toSave)
            if isLatest {
                changes.save(detected)
                settings.setLastSync(xnm: target.xnm, term: target.term, at: now)
            }
            onLog("完成：共 \(schedule.courses.count) 门课程")
            return .success(schedule)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if message.contains("NEED_CAPTCHA") {
                onLog("该教务系统需要图形验证码")
                return .needsCaptcha
            }
            lastError = message
            onLog("该学期获取失败：\(message)")
        }

        return .failure(lastError.isEmpty ? "同步失败，请稍后重试" : lastError)
    }

    /// 梧州金智的同步流程。
    ///
    /// 与 URP 的差异（逐条对应上游 `WzzyRepository` + `ScheduleRepository.syncWzzy`）：
    ///  · 没有图形验证码，登录一次到底；
    ///  · 课表接口固定 `xnxq=2026,0`，由 Python 侧写死，这里只传 week=0（全学期）；
    ///  · 学期固定为 2026-2027 学年第一学期（xnm=2026, term=1）；
    ///  · 开学日期固定 2026-08-31（由喜鹊数据双点反推），仅在此学期未设置过时写入。
    ///
    /// ⚠️ **未用真实 wzzy 账号验证**：我只有一个 URP（天津工业大学）账号。
    /// 调用链与参数逐条对着 Python 侧签名写，但「能不能真的登进去」要该校用户才能确认。
    private func syncWzzy(onLog: (String) -> Void) -> SyncOutcome {
        let s = settings.current
        guard let password = Crypto.decryptOrNil(s.passwordEnc) else {
            return .failure("密码无法解密（备份来自其他设备），请到「我的 → 教务系统账户」重新输入密码")
        }

        let cookieDir = AppPaths.ensure(AppPaths.pythonCookies).path
        _ = try? bridge.call("wzzy_bridge", "configure", [
            .string(cookieDir), .string(s.baseUrl),
        ])

        do {
            onLog("连接梧州职业学院教务…")
            onLog("登录教务系统…")

            let loginRaw: String = try bridge.call("wzzy_bridge", "login", [
                .string(s.account), .string(password), .string(s.baseUrl),
            ])

            let login = (try? JSONSerialization.jsonObject(
                with: Data(loginRaw.utf8)
            )) as? [String: Any] ?? [:]
            let loginOK = (login["ok"] as? NSNumber)?.boolValue ?? false
            guard loginOK else {
                let message = (login["message"] as? String) ?? ""
                onLog("登录失败：\(message.isEmpty ? "未知原因" : message)")
                return .failure(message.isEmpty ? "登录失败" : message)
            }
            let userName = (login["userName"] as? String) ?? ""
            let termDesc = (login["termDesc"] as? String) ?? ""
            onLog("已登录：\(userName.isEmpty ? s.account : userName)（\(termDesc)）")

            onLog("拉取全学期课表…")
            let raw: String = try bridge.call("wzzy_bridge", "fetch_schedule", [
                .string(s.account), .string(password), .int(0), .string(cookieDir),
            ])
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure("教务返回了空课表")
            }

            onLog("解析课程数据…")
            let target = TermSpec(xnm: 2026, term: 1)
            guard let schedule = Self.parseBridgeJSON(raw, account: s.account, term: target) else {
                return .failure("课表解析失败")
            }
            guard !schedule.courses.isEmpty else {
                return .failure("该学期暂无课表数据")
            }

            // 开学日期：校历文本由 Python 侧给出（2026-08-31），只在没设过时写
            if !s.hasTermStart(for: target), let day = Self.termStartEpochDay(from: raw) {
                settings.setTermStartEpochDay(day, term: target)
                onLog("已写入开学日期 2026-08-31")
            }

            onLog("检测课程异动并写入缓存…")
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let oldCached = cache.load(term: target)
            var detected: [CourseChange] = []
            if let oldCached,
               oldCached.xnm == schedule.xnm,
               oldCached.term == schedule.term,
               !oldCached.courses.isEmpty {
                detected = Self.diffSchedule(old: oldCached, new: schedule, now: now)
            }

            var toSave = schedule
            toSave.baseUrl = s.baseUrl
            let isLatest = cache.save(toSave)
            if isLatest {
                changes.save(detected)
                settings.setLastSync(xnm: target.xnm, term: target.term, at: now)
            }
            onLog("完成：共 \(schedule.courses.count) 门课程")
            return .success(schedule)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            onLog("梧州教务同步失败：\(message)")
            return .failure(message.isEmpty ? "梧州教务同步失败" : message)
        }
    }

    // MARK: - 辅助接口

    /// 返回教务后端类型；UI 用它决定是否显示验证码输入。
    func backendOf(_ baseUrl: String) -> String {
        do {
            try bridge.start()
            return try bridge.call("schedule_bridge", "backend_of", [.string(baseUrl)])
        } catch {
            return "urp"
        }
    }

    /// 取一张验证码图片（JPEG 字节）。失败返回 nil。
    func fetchCaptcha(baseUrl: String) -> Data? {
        do {
            try bridge.start()
            return try bridge.callBytes("schedule_bridge", "urp_captcha", [.string(baseUrl)])
        } catch {
            return nil
        }
    }

    /// 「换一张」：重置 Python 侧会话，避免验证码与会话错配。
    func resetCaptcha(baseUrl: String) {
        _ = try? bridge.call("schedule_bridge", "urp_reset", [.string(baseUrl)])
    }

    /// 排障：返回原始课表 JSON 片段，用于核对字段名。
    func diagnose(account: String, password: String, baseUrl: String, captcha: String) -> String {
        do {
            try bridge.start()
            return try bridge.call("schedule_bridge", "urp_diagnose", [
                .string(account), .string(password), .string(baseUrl), .string(captcha),
            ])
        } catch {
            return ""
        }
    }

    /// 按后端类型分流的排障导出。
    ///
    /// 梧州没有 `wzzy_diagnose`，所以直接走它自己的 `login` + `fetch_schedule`
    /// 把原始 JSON 拿出来 —— 这也是唯一能让我在**没有梧州账号**的情况下，
    /// 靠别人发来的一段真实响应去核对字段名、把「未验证」变成「已验证」的办法。
    func diagnoseAny(
        account: String, password: String, baseUrl: String, captcha: String = ""
    ) -> String {
        if backendOf(baseUrl) == "wzzy" {
            return diagnoseWzzy(account: account, password: password, baseUrl: baseUrl)
        }
        return diagnose(account: account, password: password, baseUrl: baseUrl, captcha: captcha)
    }

    private func diagnoseWzzy(account: String, password: String, baseUrl: String) -> String {
        do {
            try bridge.start()
        } catch {
            return "Python 运行时启动失败：\(error.localizedDescription)"
        }

        let cookieDir = AppPaths.ensure(AppPaths.pythonCookies).path
        _ = try? bridge.call("wzzy_bridge", "configure", [
            .string(cookieDir), .string(baseUrl),
        ])

        let loginRaw = (try? bridge.call("wzzy_bridge", "login", [
            .string(account), .string(password), .string(baseUrl),
        ])) ?? ""
        // 登录都没过就直接把登录响应回出去，省得对面盯着空字符串猜
        let ok = (try? JSONSerialization.jsonObject(with: Data(loginRaw.utf8)))
            .flatMap { $0 as? [String: Any] }
            .flatMap { ($0["ok"] as? NSNumber)?.boolValue } ?? false
        if !ok {
            return "登录响应（未通过）：\n" + Diagnostics.trim(loginRaw)
        }

        let raw = (try? bridge.call("wzzy_bridge", "fetch_schedule", [
            .string(account), .string(password), .int(0), .string(cookieDir),
        ])) ?? ""
        return raw.isEmpty ? "登录通过，但 fetch_schedule 返回空" : Diagnostics.trim(raw)
    }

    // MARK: - 解析（internal 供测试直接调用）

    /// 把 Python 归一化后的课表 JSON 转成 `CachedSchedule`。
    ///
    /// SDK 字段：course/place/teacher/campus/weeks_text/week_day/section/weeks_arr
    static func parseBridgeJSON(
        _ raw: String, account: String, term: TermSpec
    ) -> CachedSchedule? {
        guard let data = raw.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }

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

        // 同课程同时段条目合并周次
        var merged: [String: CourseBlock] = [:]
        var order: [String] = []
        for block in blocks {
            let key = "\(block.name)|\(block.dayOfWeek)|\(block.startPeriod)|\(block.endPeriod)|\(block.place)|\(block.teacher)"
            if var previous = merged[key] {
                previous.weeks = Array(Set(previous.weeks + block.weeks)).sorted()
                merged[key] = previous
            } else {
                merged[key] = block
                order.append(key)
            }
        }
        let courses = order
            .compactMap { merged[$0] }
            .sorted { a, b in
                if a.dayOfWeek != b.dayOfWeek { return a.dayOfWeek < b.dayOfWeek }
                return a.startPeriod < b.startPeriod
            }

        let student = StudentInfo(
            name: stringValue(root["username"]),
            studentId: account,
            className: stringValue(root["class_name"])
        )

        return CachedSchedule(
            xnm: term.xnm,
            term: term.term,
            fetchedAt: Int64(Date().timeIntervalSince1970 * 1000),
            student: student,
            courses: courses.mergeContiguousCourses()
        )
    }

    /// 从原始 JSON 里取校历开学日期（`term_start`，可能形如 "2026-9-7"）。
    static func termStartEpochDay(from raw: String) -> Int64? {
        guard let data = raw.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        let text = stringValue(root["term_start"])
        let parts = text.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3, parts.allSatisfy({ $0 > 0 }) else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        guard let date = Calendar.current.date(from: components) else { return nil }
        return EpochDay.day(from: date)
    }

    /// "1-2" → (1,2)；"3" → (3,3)；"1-2,5-6" 取第一段
    static func parseSection(_ section: String) -> (Int, Int) {
        let parts = section.components(separatedBy: CharacterSet(charactersIn: ",，"))
        let first = parts.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "1"
        let numbers = first
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { Int($0) }
        if numbers.isEmpty { return (1, 1) }
        if numbers.count == 1 { return (numbers[0], numbers[0]) }
        return (min(numbers[0], numbers[1]), max(numbers[0], numbers[1]))
    }

    /// 课程异动对比：按课名匹配，检测 新增 / 取消 / 调整（上课时间或教室变化）。
    static func diffSchedule(
        old: CachedSchedule, new: CachedSchedule, now: Int64
    ) -> [CourseChange] {
        let oldByName = Dictionary(
            grouping: old.courses.mergeContiguousCourses(), by: { $0.name }
        )
        let newByName = Dictionary(
            grouping: new.courses.mergeContiguousCourses(), by: { $0.name }
        )
        var out: [CourseChange] = []

        func slotDescription(_ course: CourseBlock) -> String {
            let dayNames = "一二三四五六日"
            let index = course.dayOfWeek - 1
            let day = (0..<7).contains(index)
                ? String(dayNames[dayNames.index(dayNames.startIndex, offsetBy: index)])
                : "?"
            let place = course.place.isEmpty ? "待定" : course.place
            return "周\(day) \(course.startPeriod)-\(course.endPeriod)节 · \(place)"
        }

        for (name, newList) in newByName {
            guard let oldList = oldByName[name] else {
                if let first = newList.min(by: { $0.startPeriod < $1.startPeriod }) {
                    out.append(CourseChange(
                        type: ChangeType.added, course: name,
                        detail: "新增 \(slotDescription(first))", detectedAt: now
                    ))
                }
                continue
            }
            func signature(_ list: [CourseBlock]) -> Set<String> {
                Set(list.map { "\($0.dayOfWeek)-\($0.startPeriod)-\($0.endPeriod)|\($0.place)" })
            }
            if signature(oldList) != signature(newList),
               let o = oldList.min(by: { $0.startPeriod < $1.startPeriod }),
               let n = newList.min(by: { $0.startPeriod < $1.startPeriod }) {
                out.append(CourseChange(
                    type: ChangeType.changed, course: name,
                    detail: "\(slotDescription(o)) → \(slotDescription(n))", detectedAt: now
                ))
            }
        }

        for (name, oldList) in oldByName where newByName[name] == nil {
            if let first = oldList.min(by: { $0.startPeriod < $1.startPeriod }) {
                out.append(CourseChange(
                    type: ChangeType.removed, course: name,
                    detail: "取消 \(slotDescription(first))", detectedAt: now
                ))
            }
        }

        // 排序：调整 > 新增 > 取消，同类按课名
        let order: [String: Int] = [
            ChangeType.changed: 0, ChangeType.added: 1, ChangeType.removed: 2,
        ]
        return out.sorted { a, b in
            let ra = order[a.type] ?? 3, rb = order[b.type] ?? 3
            if ra != rb { return ra < rb }
            return a.course < b.course
        }
    }

    // MARK: - 私有

    private enum RepositoryError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            if case .message(let text) = self { return text }
            return nil
        }
    }

    private func withFetchLock<T>(_ body: () throws -> T) rethrows -> T {
        fetchLock.lock()
        defer { fetchLock.unlock() }
        return try body()
    }

    private static func stringValue(_ any: Any?) -> String {
        if let text = any as? String { return text }
        if let number = any as? NSNumber { return number.stringValue }
        guard let any else { return "" }
        return String(describing: any)
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func boolValue(_ any: Any?) -> Bool {
        if let number = any as? NSNumber { return number.boolValue }
        if let text = any as? String { return text == "true" || text == "1" }
        return false
    }
}

// MARK: - PyBridge 参数的类型前缀

/// C 层用 "s:" / "i:" / "b:" 前缀区分参数类型，这里做成一个小的值类型，
/// 避免调用点手写字符串前缀写错。
extension ScheduleRepository {

    enum PythonArgument {
        case string(String)
        case int(Int)
        case bool(Bool)

        var encoded: String {
            switch self {
            case .string(let value): return "s:" + value
            case .int(let value): return "i:\(value)"
            case .bool(let value): return "b:\(value ? 1 : 0)"
            }
        }
    }
}

extension PyBridge {
    /// 用 `PythonArgument` 调用，内部转成 C 层认识的前缀字符串。
    func call(
        _ module: String, _ function: String,
        _ args: [ScheduleRepository.PythonArgument]
    ) throws -> String {
        try call(module, function, args.map(\.encoded))
    }

    /// 返回 bytes 的重载（验证码）。
    func callBytes(
        _ module: String, _ function: String,
        _ args: [ScheduleRepository.PythonArgument]
    ) throws -> Data {
        try callBytes(module, function, args.map(\.encoded))
    }
}
