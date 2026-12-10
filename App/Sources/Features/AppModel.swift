import Foundation
import Observation
import WidgetKit

/// 全局状态：设置、课表缓存、同步流程。
///
/// 所有阻塞动作（Python 调用、网络）都丢到后台队列，
/// 结果通过 `DispatchQueue.main.async` 回到主线程更新状态。
@MainActor
@Observable
final class AppModel {

    enum Phase: Equatable {
        case idle
        case syncing(String)
        case failed(String)

        /// 提示文案（同步中/失败时才有）
        var message: String {
            switch self {
            case .idle: return ""
            case .syncing(let text): return text
            case .failed(let text): return text
            }
        }

        var isSyncing: Bool {
            if case .syncing = self { return true }
            return false
        }
    }

    // MARK: - 可观察状态

    var settings: AppSettings
    var schedule: CachedSchedule?
    var phase: Phase = .idle
    /// 仅在登录同步成功后递增，验证码弹窗和登录失败不会触发查询刷新。
    var sessionRevision = 0

    /// 当前查看的周次（1 起）；0 表示还没确定
    var week: Int = 0

    /// 验证码弹窗
    var captchaImage: Data?
    var captchaText: String = ""
    var isCaptchaPresented: Bool = false

    /// 同步进度日志（登录后的进度页用）
    var logLines: [String] = []

    /// 节假日安排，按 `yyyy-MM-dd` 索引。为空时表头不标注。
    var holidays: [String: HolidayDay] = [:]

    /// 调课 / 停课规则（内存副本）。
    ///
    /// 之前每次渲染都去读磁盘，而且写盘后没有任何状态变化 → 界面不刷新。
    /// 现在内存里存一份，改动时先写盘再更新这里，SwiftUI 才会重算。
    var adjustments: [CourseAdjustment] = []

    /// 新手引导进度。`completed == false` 时顶层显示引导页。
    var welcome: WelcomeProgress = WelcomeProgress(completed: true, step: 0)

    // MARK: - 依赖

    private let settingsStore: SettingsStore
    private let cache: ScheduleCache
    private let repository: ScheduleRepository
    private let adjustmentStore: CourseAdjustmentStore

    init(
        settingsStore: SettingsStore = SettingsStore(),
        cache: ScheduleCache = ScheduleCache(),
        repository: ScheduleRepository? = nil
    ) {
        RetiredPowerPaymentCleanup.clear()
        self.settingsStore = settingsStore
        self.cache = cache
        self.repository = repository ?? ScheduleRepository(
            settings: settingsStore, cache: cache
        )

        let loaded = settingsStore.current
        self.settings = loaded
        self.schedule = cache.load()
        self.adjustmentStore = CourseAdjustmentStore()
        self.adjustments = self.adjustmentStore.load()

        // 有缓存就先按缓存推算周次，避免首屏显示「第 0 周」
        if loaded.termStartEpochDay > 0 {
            self.week = EffectiveCourses.currentWeek(loaded)
        } else if let schedule = self.schedule {
            let term = TermSpec(xnm: schedule.xnm, term: schedule.term)
            let start = loaded.termStart(for: term)
            self.week = TermCalculator.weekOf(termStart: start)
        }

        // 新手引导：老用户沿用存档；新装但已有账号/课表数据的（比如重装），
        // 视为已完成，别让人再看一遍欢迎页。
        let hasExistingProfile = !loaded.account.isEmpty || self.schedule != nil
        self.welcome = WelcomeProgress.resolve(
            initialized: loaded.welcomeInitialized,
            completed: loaded.welcomeCompleted,
            step: loaded.welcomeStep,
            hasExistingProfile: hasExistingProfile
        )
    }

    // MARK: - 派生状态

    var isLoggedIn: Bool {
        !settings.account.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var weekCount: Int { settings.termWeeks }

    /// 现在处于学期的哪个阶段。课表页与日程页都用它，避免两边各算一套。
    var termPhase: TermPhase {
        EffectiveCourses.phase(settings, term: scheduleTerm)
    }

    /// 当前课表对应的学期；没有课表时返回 nil，由推算逻辑自己决定。
    var scheduleTerm: TermSpec? {
        guard let schedule else { return nil }
        return TermSpec(xnm: schedule.xnm, term: schedule.term)
    }

    /// 学期起始日是用户设的，还是按校历推算的。
    /// 推算值要在课表页说明来源，不能让用户以为是自己设的。
    var termStartIsDerived: Bool {
        EffectiveCourses.effectiveStart(settings, term: scheduleTerm).derived
    }

    /// 某周要显示的课程（已套用停课/调课/隐藏规则，并按周过滤）。
    /// 直接用内存里的课表，不回读磁盘。
    func courses(forWeek week: Int) -> [CourseBlock] {
        guard let schedule else { return [] }
        let merged = mergedCourses(schedule, settings)
        return EffectiveCourses.visibleCourses(
            settings, courses: merged, week: week, adjustments: adjustments
        )
    }

    var currentCourses: [CourseBlock] { courses(forWeek: week) }

    /// 全学期课程（教务 + 手动添加），不做周过滤。统计、画像这类功能用它。
    var allCourses: [CourseBlock] {
        guard let schedule else { return [] }
        return mergedCourses(schedule, settings)
    }

    /// 网格需要多少行：至少 8，最多到实际最大节次
    var periodRows: Int {
        let maxPeriod = currentCourses.map(\.endPeriod).max() ?? 0
        return max(8, maxPeriod)
    }

    var periodTimes: [PeriodTime] { settings.periodTimes() }

    var visibleDays: Int { settings.showWeekend ? 7 : 5 }

    // MARK: - 操作

    func setWeek(_ value: Int) {
        week = min(max(value, 1), max(weekCount, 1))
    }

    /// 正在同步中
    var isSyncing: Bool { phase.isSyncing }

    func stepWeek(_ delta: Int) {
        setWeek(week + delta)
    }

    /// 登录并同步。captcha 为空时若教务需要验证码，会走 .needsCaptcha 分支。
    func login(account: String, password: String, baseUrl: String) {
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAccount.isEmpty, !password.isEmpty else {
            phase = .failed("请填写账号和密码")
            return
        }

        let encrypted: String
        do {
            encrypted = try Crypto.encrypt(password)
        } catch {
            phase = .failed("本地加密失败：\(error.localizedDescription)")
            return
        }

        settingsStore.update { settings in
            settings.account = trimmedAccount
            settings.passwordEnc = encrypted
            settings.baseUrl = baseUrl
            settings.rememberPassword = true
        }
        settings = settingsStore.current
        startSync(captcha: nil)
    }

    /// 重新登录：用已保存的账号与密码重新走一遍同步。
    ///
    /// 考试安排、成绩这些页面各自查询时，会话可能已过期（Python 侧抛 NEED_CAPTCHA）。
    /// 之前界面只写一句「需要重新登录教务系统」，没有任何入口 ——
    /// 用户只能猜去哪里登录。现在这个入口复用主流程：
    /// 触发同步 → 教务要验证码就弹验证码框 → 输入后继续同步。
    @discardableResult
    func reloginWithSavedCredentials(requireCaptcha: Bool = false) -> Bool {
        let account = settings.account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty else {
            phase = .failed("还没有保存教务账号，请先到「我的」里登录一次")
            return false
        }
        guard Crypto.decryptOrNil(settings.passwordEnc) != nil else {
            phase = .failed("保存的密码无法解密（可能在别的设备上加密过），请重新输入密码")
            return false
        }
        if case .syncing = phase { return false }
        if requireCaptcha {
            phase = .syncing("获取验证码…")
            prepareCaptcha(reset: true)
        } else {
            startSync(captcha: nil)
        }
        return true
    }

    /// 带验证码重试
    func submitCaptcha() {
        let code = captchaText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        isCaptchaPresented = false
        captchaText = ""
        startSync(captcha: code)
    }

    func refreshCaptcha() {
        let baseUrl = settings.baseUrl
        let repo = repository
        DispatchQueue.global(qos: .userInitiated).async {
            repo.resetCaptcha(baseUrl: baseUrl)
            let image = repo.fetchCaptcha(baseUrl: baseUrl)
            DispatchQueue.main.async { [weak self] in
                self?.captchaImage = image
                self?.captchaText = ""
            }
        }
    }

    func startSync(captcha: String?) {
        if case .syncing = phase { return }
        phase = .syncing("开始同步…")
        logLines = []
        let repo = repository

        let logger: (String) -> Void = { line in
            DispatchQueue.main.async { [weak self] in
                self?.logLines.append(line)
                self?.phase = .syncing(line)
            }
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = repo.sync(captcha: captcha, onLog: logger)
            DispatchQueue.main.async { [weak self] in
                self?.apply(outcome)
            }
        }
    }

    /// 恢复备份之后重新读一遍磁盘。
    ///
    /// 备份恢复是**直接覆盖容器里的文件**，而 AppModel 内存里还是恢复前的数据。
    /// 不重读的话，用户会看到一个「恢复了但界面没变」的状态，只能靠杀进程解决。
    /// 这里把设置、课表缓存、周次全部重新载入，并刷新小组件与提醒。
    func reloadAfterRestore() {
        settings = settingsStore.current
        schedule = cache.load()
        week = EffectiveCourses.currentWeek(settings, term: schedule.map { TermSpec(xnm: $0.xnm, term: $0.term) })
        phase = .idle
        refreshWidgetSnapshot()
        Task { await rescheduleReminders() }
    }

    /// 导出原始课表响应（排障用）。
    ///
    /// URP 的诊断接口要带着验证码登录，所以：
    ///  · 会话还活着时能直接拿到原始 JSON（字段名核对用）；
    ///  · 会话过期会返回 NEED_CAPTCHA，这时提示用户先同步一次再回来。
    func rawScheduleDump() -> String {
        guard let password = Crypto.decryptOrNil(settings.passwordEnc) else {
            return "本地密码无法解密：请到「我的 → 教务系统账户」重新输入一次密码"
        }
        let dump = repository.diagnose(
            account: settings.account, password: password, baseUrl: settings.baseUrl,
            captcha: ""
        )
        if dump.isEmpty { return "没有拿到任何响应（网络或会话问题）" }
        if dump.contains("NEED_CAPTCHA") {
            return "会话里没有有效验证码：先点「立即重新同步」完成一次登录，再回来导出。"
        }
        // 不是 JSON 就直说，别让用户把一段错误页当课表发出去
        if !Diagnostics.looksLikeJSON(dump) {
            return "返回的不是 JSON（可能是登录页或错误页）：\n" + Diagnostics.trim(dump)
        }
        return Diagnostics.trim(dump)
    }

    // MARK: - 调课 / 停课

    /// 新增或覆盖一条规则，并立刻刷新内存副本（SwiftUI 需要状态变化才会重算）。
    /// - Returns: 是否写盘成功。失败时界面要提示，不能假装生效。
    @discardableResult
    func upsertAdjustment(_ item: CourseAdjustment) -> Bool {
        let ok = adjustmentStore.upsert(item)
        adjustments = adjustmentStore.load()
        refreshWidgetSnapshot()
        Task { await rescheduleReminders() }
        return ok
    }

    @discardableResult
    func removeAdjustment(_ item: CourseAdjustment) -> Bool {
        let ok = adjustmentStore.remove(item)
        adjustments = adjustmentStore.load()
        refreshWidgetSnapshot()
        Task { await rescheduleReminders() }
        return ok
    }

    /// 某门课在某一周已有的规则（详情页据此显示「撤销」）
    func adjustments(forCourse key: String, week: Int) -> [CourseAdjustment] {
        adjustments.filter { $0.courseKey == key && $0.week == week }
    }

    /// 当前课表对应的学期
    var termSpec: TermSpec {
        if let schedule {
            return TermSpec(xnm: schedule.xnm, term: schedule.term)
        }
        return TermCalculator.autoTerm()
    }

    /// 新手引导：走完一步、回退、直接结束。
    ///
    /// 进度落盘用的是既有的 `welcomeStep` / `welcomeCompleted` 字段，
    /// 所以杀进程再进来能从断点继续。
    func setWelcomeStep(_ step: Int) {
        welcome.step = min(max(step, 0), WelcomeProgress.lastStep)
        updateSettings { $0.welcomeStep = welcome.step }
    }

    func completeWelcome() {
        welcome.completed = true
        welcome.step = WelcomeProgress.lastStep
        updateSettings { settings in
            settings.welcomeCompleted = true
            settings.welcomeInitialized = true
            settings.welcomeStep = WelcomeProgress.lastStep
        }
    }

    /// 供 `.refreshable` 使用：发起同步并**等到结束**再返回。    ///
    /// `startSync` 是「点火就返回」的，直接放进 refreshable 会让下拉指示器立刻收起，
    /// 用户以为没反应。这里轮询 phase，最多等 90 秒（同步本身有超时）。
    func syncAwaiting(captcha: String? = nil) async {
        if case .syncing = phase { return }
        startSync(captcha: captcha)

        let deadline = Date().addingTimeInterval(90)
        while case .syncing = phase {
            if Date() > deadline { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
    }

    func apply(_ outcome: ScheduleRepository.SyncOutcome) {
        switch outcome {
        case .success(let schedule):
            self.schedule = schedule
            self.settings = settingsStore.current
            self.week = EffectiveCourses.currentWeek(self.settings)
            self.phase = .idle
            self.sessionRevision += 1
            refreshWidgetSnapshot()
            Task { await self.rescheduleReminders() }

        case .failure(let message):
            self.phase = .failed(message)

        case .needsCaptcha:
            self.phase = .idle
            prepareCaptcha()
        }
    }

    private func prepareCaptcha(reset: Bool = false) {
        let baseUrl = settings.baseUrl
        let repo = repository
        DispatchQueue.global(qos: .userInitiated).async {
            if reset { repo.resetCaptcha(baseUrl: baseUrl) }
            let image = repo.fetchCaptcha(baseUrl: baseUrl)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if reset { self.phase = .idle }
                self.captchaImage = image
                self.captchaText = ""
                self.isCaptchaPresented = true
            }
        }
    }

    /// 修改设置并立即持久化，同时刷新内存里的副本。
    func updateSettings(_ transform: (inout AppSettings) -> Void) {
        settingsStore.update(transform)
        settings = settingsStore.current
    }

    /// 把「今天上什么课」写进 App Group 容器，并让 Widget 重绘。
    func refreshWidgetSnapshot() {
        let snapshot = WidgetSnapshotBuilder.make(schedule: schedule, settings: settings)
        WidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// App 回到前台时要做的事。
    ///
    /// iOS 与 Android 的关键差异：
    ///  · 通知排期只有 7 天有效，不重排就会「某天开始收不到提醒」；
    ///  · 没有后台定时任务，自动备份只能挂在进前台这个时机。
    func handleForeground() {
        refreshWidgetSnapshot()
        Task { await rescheduleReminders() }
        Task { await loadHolidays() }
        DispatchQueue.global(qos: .utility).async {
            _ = BackupManager().autoBackupIfNeeded()
        }
    }

    /// 拉取节假日（网络优先、失败回落缓存）。
    ///
    /// 一个学期会跨两个自然年，所以把「今年」「明年」「学期起始年」都拉一遍；
    /// 拿不到就保持空表 —— 表头只是不标注，不影响课表本身。
    func loadHolidays() async {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let thisYear = calendar.component(.year, from: Date())
        var years: Set<Int> = [thisYear, thisYear + 1]

        if settings.termStartEpochDay > 0 {
            let start = EpochDay.date(from: settings.termStartEpochDay)
            let startYear = calendar.component(.year, from: start)
            years.insert(startYear)
            years.insert(startYear + 1)
        }

        var merged: [String: HolidayDay] = [:]
        for year in years.sorted() {
            let days = await HolidayRepo.load(year: year)
            for day in days { merged[day.date] = day }
        }
        if !merged.isEmpty { holidays = merged }
    }

    /// 重排上课提醒。iOS 没有「到点现算」，只能在进前台/同步成功后重排未来 7 天。
    func rescheduleReminders() async {
        guard let schedule else { return }
        let courses = mergedCourses(schedule, settings)
        let term = TermSpec(xnm: schedule.xnm, term: schedule.term)
        await ClassReminderScheduler.reschedule(
            settings: settings, courses: courses, term: term
        )
    }

    func signOut() {
        RetiredPowerPaymentCleanup.clear()
        settingsStore.update { settings in
            settings.account = ""
            settings.passwordEnc = ""
        }
        settings = settingsStore.current
        cache.clear()
        schedule = nil
        week = 0
        phase = .idle
        WidgetSnapshotStore.clear()
        WidgetCenter.shared.reloadAllTimelines()
        Task { await ClassReminderScheduler.cancelAll() }
    }
}
