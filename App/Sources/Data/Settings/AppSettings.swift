import Foundation

// MARK: - 与 Kotlin `data/local/SettingsStore.kt` 的 AppSettings 一一对应

enum SchedRDefaults {
    /// URP 教务系统默认入口（登录页 /login，验证码 /img/captcha.jpg）
    static let urpBaseURL = "https://jwxs.tiangong.edu.cn"
    static let defaultBaseURL = urpBaseURL
    /// 梧州职业学院金智教务入口（无验证码，纯 Python 签名）
    static let wzzyBaseURL = "http://222.217.195.24:805/wzzyjw"
    /// 更新清单（Gitee raw，国内可达性比 api.github.com 稳定）
    static let updateManifest = "https://gitee.com/A3238267611/SchedR/raw/main/update.json"
}

/// 登录页可选的学校预设。
/// 每所学校对应一套完全不同的教务协议，「地址 + 后端类型」绑在一起，
/// 用户选学校就等于选定后端。
struct SchoolPreset: Identifiable, Hashable {
    let name: String
    let baseUrl: String
    let note: String
    /// 列表与字段里显示的短标记，例如 URP / 金智
    let short: String
    /// 学习页校名下方那行英文
    let english: String

    var id: String { baseUrl }

    init(name: String, baseUrl: String, note: String, short: String = "", english: String = "") {
        self.name = name
        self.baseUrl = baseUrl
        self.note = note
        self.short = short
        self.english = english
    }
}

let schoolPresets: [SchoolPreset] = [
    SchoolPreset(
        name: "天津工业大学",
        baseUrl: SchedRDefaults.urpBaseURL,
        note: "URP 教务 · 登录需图形验证码",
        short: "URP",
        english: "TIANGONG UNIVERSITY"
    ),
    SchoolPreset(
        name: "梧州职业学院",
        baseUrl: SchedRDefaults.wzzyBaseURL,
        note: "金智教务 · 免验证码 · 支持调课提醒",
        short: "金智",
        english: "WUZHOU VOCATIONAL COLLEGE"
    ),
]

/// 本地设置全集。
/// 存储形态对应 Android 的 DataStore Preferences：逐 key 存取，
/// 复杂值（作息表、隐藏课程、课程标签）按 JSON 字符串存。
///
/// ## ⚠️ 一部分字段在 iOS 上没有任何作用
///
/// 这些字段是从 Android 的 `SettingsStore` 原样搬过来的，**保留是为了兼容备份**：
/// 导入 Android 的备份时能把它们读进来，再导出去时也还在，不会丢数据。
/// 但 iOS 版没有任何代码读它们，界面也没有开关 —— 不要以为改了有反应。
///
/// **Android 专属机制，iOS 没有对应物**
/// - `predictiveBack`：Android 14 的预测性返回手势
/// - `urpHeartbeatServiceEnabled` / `wzzyKeepAliveEnabled`：
///   Android 的前台服务/定时任务，用来后台轮询课表变化。
///   iOS 没有后台定时能力，改由「App 回到前台时重排提醒 + 自动备份」
/// - `pollWindowStart` / `pollWindowEnd` / `pollStartMinute` / `pollEndMinute`
///   / `pollWindowText` / `wzzyPollStart` / `wzzyPollEnd`：上面那套轮询的时间窗
/// - `autoAlarmEnabled` / `alarmFirstTime` / `alarmSecondTime` / `alarmTodayNote`
///   / `alarmExactPermissionOk`：Android 的 `AlarmManager` 闹钟与精确闹钟权限。
///   iOS 用本地通知（`ClassReminderScheduler`），没有「精确闹钟权限」这个概念
/// - `skippedUpdateVersion` / `lastUpdateCheckAt` / `updateManifestUrl`：
///   Android 自更新（下载 APK 安装）。iOS 只能走 App Store
///
/// **功能未移植**
/// - `weatherLat` / `weatherLon` / `weatherCity`：天气卡片
/// - `tuitionFee`：学费统计
/// - `nameOverrides`：课程改名，已被 `courseMeta` 取代
/// - `studyBaseUrl`：让「学习页」指向另一所学校（多学校账号体系未移植）
/// - `periodsFollowSync`：同步时用教务作息覆盖本机作息
/// - `welcomeInitialized` / `welcomeCompleted`：首次启动引导页
/// - `widgetDarkMode`：小组件跟随系统深浅色即可，不需要单独开关
struct AppSettings: Codable, Equatable {
    var account: String = ""
    var passwordEnc: String = ""
    var baseUrl: String = SchedRDefaults.defaultBaseURL

    /// 学习页自己的教务地址。
    /// `baseUrl` 决定「课表从哪来」，改了课表就会换学校；
    /// 而查成绩/考试经常是临时去另一所学校看一眼，不该连带改课表。
    /// 空串表示「跟课表同一所」。
    var studyBaseUrl: String = ""

    var rememberPassword: Bool = true
    var predictiveBack: Bool = false
    /// system / light / dark
    var themeMode: String = "system"
    /// 小组件外观，独立于 themeMode（系统夜间模式只认系统设置）
    var widgetDarkMode: String = "system"
    var welcomeInitialized: Bool = false
    var welcomeCompleted: Bool = false
    var welcomeStep: Int = 0
    /// 0 表示自动推算学期起始日（自 1970-01-01 起的天数）
    var termStartEpochDay: Int64 = 0
    var termStartXnm: Int = 0
    var termStartTerm: Int = 0
    var lastXnm: Int = 0
    var lastTerm: Int = 0
    var lastSyncAt: Int64 = 0
    var periodTimesJson: String = ""
    /// 节次是否跟随教务自动补齐（只补不删）
    var periodsFollowSync: Bool = true
    /// 学期总周数
    var termWeeks: Int = 16
    var showWeekend: Bool = true
    var holidayMark: Bool = true
    var holidayRestMark: Bool = true
    /// 被单独取消标注的日期（yyyy-MM-dd）
    var holidayHidden: [String] = []

    /// 是否用前台服务保持教务会话。
    /// 默认关闭：会在状态栏留常驻通知。关闭时仍有后台心跳兜底，只是时效差。
    var urpHeartbeatServiceEnabled: Bool = false
    /// 梧州「后台保持登录」：只做 60 分钟一次的会话探活，不轮询成绩、不自动重登
    /// （金智按失败次数锁号，后台替用户重登太危险）。
    var wzzyKeepAliveEnabled: Bool = false
    var wzzyPollStart: String = "07:00"
    var wzzyPollEnd: String = "23:00"
    /// 轮询时段开始 HH:mm（没有独立的「启用时段」开关，时段本身就是判断条件）
    var pollWindowStart: String = "06:00"
    /// 轮询时段结束 HH:mm。24:00 表示到当天结束
    var pollWindowEnd: String = "24:00"

    var autoAlarmEnabled: Bool = false
    var alarmFirstTime: String = "07:45"
    var alarmSecondTime: String = "09:40"
    /// 当前已设置的闹钟描述，用于设置页回显（空串表示当前没设）
    var alarmTodayNote: String = ""
    /// 精确闹钟权限状态。Android 12+ 需手动授权；
    /// iOS 无此概念（用本地通知），保留字段仅为数据兼容。
    var alarmExactPermissionOk: Bool = true

    var nickname: String = ""
    var weatherLat: Double = 0.0
    var weatherLon: Double = 0.0
    var weatherCity: String = ""

    var classReminderEnabled: Bool = true
    var classReminderBefore: Bool = true
    var classReminderOnStart: Bool = true
    var classReminderOnEnd: Bool = false
    var classReminderAdvanceMinutes: Int = 10

    /// 本地隐藏的课程（stableKey 集合，仅影响显示，不影响同步数据）
    var hiddenCourses: Set<String> = []
    /// 桌面小组件课程显示简称（课名 → 简称）
    var nameOverrides: [String: String] = [:]
    /// 每门课的本地标签：类型 / 学分 / 硬核标记（统计页画像用）
    var courseMeta: [String: CourseMeta] = [:]

    var tuitionFee: Int = 6000
    /// 用户手动添加的课程（本地，与教务课表合并显示）
    var customCourses: [CustomCourse] = []
    /// 统计页「空闲时间块分析」：用户手动添加的每周重复事务占用
    var busyBlocks: [BusyBlock] = []

    var skippedUpdateVersion: String = ""
    var lastUpdateCheckAt: Int64 = 0
    var updateManifestUrl: String = SchedRDefaults.updateManifest

    init() {}

    // MARK: - 学期起始日

    func hasTermStart(for term: TermSpec) -> Bool {
        if termStartEpochDay <= 0 { return false }
        let ownerXnm = termStartXnm > 0 ? termStartXnm : lastXnm
        let ownerTerm = termStartTerm > 0 ? termStartTerm : lastTerm
        return ownerXnm == term.xnm && ownerTerm == term.term
    }

    /// 该学期的起始日。用户没设过就按校历规则推算。
    func termStart(for term: TermSpec, calendar: Calendar = .current) -> Date {
        if hasTermStart(for: term) {
            return EpochDay.date(from: termStartEpochDay, calendar: calendar)
        }
        return TermCalculator.defaultTermStart(xnm: term.xnm, term: term.term, calendar: calendar)
    }

    // MARK: - 轮询时段

    /// 把 "HH:mm" 解析成当天分钟数，"24:00" 视为 1440。
    private func parseMinuteOfDay(_ text: String, fallback: Int) -> Int {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t == "24:00" || t == "24:0" || t == "24" { return 24 * 60 }
        let parts = t.split(separator: ":")
        guard parts.count == 2 else { return fallback }
        guard let h = Int(parts[0]), let m = Int(parts[1]) else { return fallback }
        guard (0...23).contains(h), (0...59).contains(m) else { return fallback }
        return h * 60 + m
    }

    var pollStartMinute: Int { parseMinuteOfDay(pollWindowStart, fallback: 6 * 60) }
    var pollEndMinute: Int { parseMinuteOfDay(pollWindowEnd, fallback: 24 * 60) }

    /// 现在是否应该轮询。
    ///  · 总开关关着 → 一律不轮询（时段设置不能覆盖手动关闭）
    ///  · 起止相同 → 视为全天
    ///  · start > end 时按跨午夜区间处理
    func shouldPollAt(nowMinuteOfDay: Int) -> Bool {
        guard urpHeartbeatServiceEnabled else { return false }
        let s = pollStartMinute
        let e = pollEndMinute
        if s == e { return true }
        if s < e { return nowMinuteOfDay >= s && nowMinuteOfDay < e }
        return nowMinuteOfDay >= s || nowMinuteOfDay < e
    }

    func shouldPollNow(calendar: Calendar = .current) -> Bool {
        let comps = calendar.dateComponents([.hour, .minute], from: Date())
        let minute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return shouldPollAt(nowMinuteOfDay: minute)
    }

    var pollWindowText: String { "\(pollWindowStart) – \(pollWindowEnd)" }

    // MARK: - 作息表

    /// 解析作息表并统一裁到 10 节。
    /// 只改默认值不够：手机里已经存了 12 节的时间表，默认值只在「从未设置过」时生效，
    /// 所以读取时统一裁掉超出部分，旧数据也能立即生效。只截断不重排。
    func periodTimes() -> [PeriodTime] {
        let stored: [PeriodTime]
        if periodTimesJson.trimmingCharacters(in: .whitespaces).isEmpty {
            stored = defaultPeriodTimes()
        } else if let data = periodTimesJson.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([PeriodTime].self, from: data) {
            stored = decoded
        } else {
            stored = defaultPeriodTimes()
        }
        return stored.filter { $0.period <= 10 }.sorted { $0.period < $1.period }
    }
}

// MARK: - Codable（备份/恢复用，缺字段按默认值兜底）

private extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        guard let decoded = try? decodeIfPresent(T.self, forKey: key) else { return fallback }
        return decoded ?? fallback
    }
}

extension AppSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        account = c.value(.account, d.account)
        passwordEnc = c.value(.passwordEnc, d.passwordEnc)
        baseUrl = c.value(.baseUrl, d.baseUrl)
        studyBaseUrl = c.value(.studyBaseUrl, d.studyBaseUrl)
        rememberPassword = c.value(.rememberPassword, d.rememberPassword)
        predictiveBack = c.value(.predictiveBack, d.predictiveBack)
        themeMode = c.value(.themeMode, d.themeMode)
        widgetDarkMode = c.value(.widgetDarkMode, d.widgetDarkMode)
        welcomeInitialized = c.value(.welcomeInitialized, d.welcomeInitialized)
        welcomeCompleted = c.value(.welcomeCompleted, d.welcomeCompleted)
        welcomeStep = c.value(.welcomeStep, d.welcomeStep)
        termStartEpochDay = c.value(.termStartEpochDay, d.termStartEpochDay)
        termStartXnm = c.value(.termStartXnm, d.termStartXnm)
        termStartTerm = c.value(.termStartTerm, d.termStartTerm)
        lastXnm = c.value(.lastXnm, d.lastXnm)
        lastTerm = c.value(.lastTerm, d.lastTerm)
        lastSyncAt = c.value(.lastSyncAt, d.lastSyncAt)
        periodTimesJson = c.value(.periodTimesJson, d.periodTimesJson)
        periodsFollowSync = c.value(.periodsFollowSync, d.periodsFollowSync)
        termWeeks = c.value(.termWeeks, d.termWeeks)
        showWeekend = c.value(.showWeekend, d.showWeekend)
        holidayMark = c.value(.holidayMark, d.holidayMark)
        holidayRestMark = c.value(.holidayRestMark, d.holidayRestMark)
        holidayHidden = c.value(.holidayHidden, d.holidayHidden)
        urpHeartbeatServiceEnabled = c.value(.urpHeartbeatServiceEnabled, d.urpHeartbeatServiceEnabled)
        wzzyKeepAliveEnabled = c.value(.wzzyKeepAliveEnabled, d.wzzyKeepAliveEnabled)
        wzzyPollStart = c.value(.wzzyPollStart, d.wzzyPollStart)
        wzzyPollEnd = c.value(.wzzyPollEnd, d.wzzyPollEnd)
        pollWindowStart = c.value(.pollWindowStart, d.pollWindowStart)
        pollWindowEnd = c.value(.pollWindowEnd, d.pollWindowEnd)
        autoAlarmEnabled = c.value(.autoAlarmEnabled, d.autoAlarmEnabled)
        alarmFirstTime = c.value(.alarmFirstTime, d.alarmFirstTime)
        alarmSecondTime = c.value(.alarmSecondTime, d.alarmSecondTime)
        alarmTodayNote = c.value(.alarmTodayNote, d.alarmTodayNote)
        alarmExactPermissionOk = c.value(.alarmExactPermissionOk, d.alarmExactPermissionOk)
        nickname = c.value(.nickname, d.nickname)
        weatherLat = c.value(.weatherLat, d.weatherLat)
        weatherLon = c.value(.weatherLon, d.weatherLon)
        weatherCity = c.value(.weatherCity, d.weatherCity)
        classReminderEnabled = c.value(.classReminderEnabled, d.classReminderEnabled)
        classReminderBefore = c.value(.classReminderBefore, d.classReminderBefore)
        classReminderOnStart = c.value(.classReminderOnStart, d.classReminderOnStart)
        classReminderOnEnd = c.value(.classReminderOnEnd, d.classReminderOnEnd)
        classReminderAdvanceMinutes = c.value(.classReminderAdvanceMinutes, d.classReminderAdvanceMinutes)
        hiddenCourses = c.value(.hiddenCourses, d.hiddenCourses)
        nameOverrides = c.value(.nameOverrides, d.nameOverrides)
        courseMeta = c.value(.courseMeta, d.courseMeta)
        tuitionFee = c.value(.tuitionFee, d.tuitionFee)
        customCourses = c.value(.customCourses, d.customCourses)
        busyBlocks = c.value(.busyBlocks, d.busyBlocks)
        skippedUpdateVersion = c.value(.skippedUpdateVersion, d.skippedUpdateVersion)
        lastUpdateCheckAt = c.value(.lastUpdateCheckAt, d.lastUpdateCheckAt)
        updateManifestUrl = c.value(.updateManifestUrl, d.updateManifestUrl)
    }
}

// MARK: - 日期天数换算（对应 Kotlin 的 LocalDate / toEpochDay）

enum EpochDay {
    /// 以「本地时区的 1970-01-01」为基准累加天数。
    /// 与 Android 的 LocalDate.toEpochDay() 等价：两者都是纯日期差，
    /// 用 UTC 还是本地时区算基准都不影响差值。
    static func date(from day: Int64, calendar: Calendar = .current) -> Date {
        var comps = DateComponents()
        comps.year = 1970
        comps.month = 1
        comps.day = 1
        let base = calendar.startOfDay(for: calendar.date(from: comps) ?? Date(timeIntervalSince1970: 0))
        return calendar.date(byAdding: .day, value: Int(day), to: base) ?? base
    }

    static func day(from date: Date, calendar: Calendar = .current) -> Int64 {
        var comps = DateComponents()
        comps.year = 1970
        comps.month = 1
        comps.day = 1
        let base = calendar.startOfDay(for: calendar.date(from: comps) ?? Date(timeIntervalSince1970: 0))
        let days = calendar.dateComponents([.day], from: base, to: calendar.startOfDay(for: date)).day ?? 0
        return Int64(days)
    }
}
