import Foundation
import Observation

/// 电费查询的状态机：登录 → 四级选择 → 读表。
///
/// token 复用规则见 `PowerConfig.needsLogin`：少于 60 天就直接用存下的 token，
/// 超过就静默重登一次（密码用 Crypto 解出来）。
@MainActor
@Observable
final class PowerModel {

    enum Phase: Equatable {
        case idle
        case working(String)
        case failed(String)
    }

    var config: PowerConfig
    var phase: Phase = .idle

    var campuses: [PowerAPI.Node] = []
    var buildings: [PowerAPI.Node] = []
    var floors: [PowerAPI.Node] = []
    var rooms: [PowerAPI.Node] = []

    private let store: PowerStore
    private let historyStore: PowerHistoryStore

    /// 历次读表记录（最近 30 天）。趋势全靠它推。
    var history: [PowerPoint] = []

    init(store: PowerStore = PowerStore(), historyStore: PowerHistoryStore = PowerHistoryStore()) {
        self.store = store
        self.historyStore = historyStore
        self.config = store.load()
        self.history = historyStore.load()
    }

    // MARK: - 趋势（由 `history` 推出来，不落盘）

    /// 每日用电量，按天升序
    var dailyUsage: [DailyUsage] {
        PowerTrend.daily(history, deviceCode: config.deviceCode)
    }

    /// 最近 7 天日均
    var averageDaily: Double? {
        PowerTrend.averageDaily(dailyUsage)
    }

    /// 按当前日均估算还能用几天
    var estimatedDaysLeft: Double? {
        guard let battery = PowerTrend.parseReading(config.battery) else { return nil }
        return PowerTrend.daysLeft(battery: battery, average: averageDaily)
    }

    /// 有充值的日子
    var rechargeDays: Set<Int64> {
        Set(PowerTrend.rechargeDays(history, deviceCode: config.deviceCode))
    }

    /// 拆掉绑定或退出时把历史也清掉，避免换房间后曲线串户
    func clearHistory() {
        historyStore.clear()
        history = []
    }

    var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    var errorText: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    // MARK: - 登录

    func login(account: String, password: String) async {
        let trimmed = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !password.isEmpty else {
            phase = .failed("请填写学号和密码")
            return
        }
        guard let encrypted = try? Crypto.encrypt(password) else {
            phase = .failed("本地加密失败")
            return
        }

        phase = .working("正在登录缴费平台…")
        do {
            let session = try await PowerAPI.login(sno: trimmed, password: password)
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            config = store.update {
                $0.account = trimmed
                $0.passwordEnc = encrypted
                $0.token = session.token
                $0.tokenAt = now
                // 换账号要清掉旧的层级绑定，否则会读到别人宿舍
                $0.campusId = ""; $0.campusName = ""
                $0.buildingId = ""; $0.buildingName = ""
                $0.floorId = ""; $0.floorName = ""
                $0.roomId = ""; $0.roomName = ""
                $0.battery = ""; $0.deviceName = ""; $0.deviceCode = ""; $0.meterAt = 0
            }
            phase = .idle
            await loadCampuses()
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    // MARK: - 四级选择

    func loadCampuses() async {
        await withToken { token in
            self.phase = .working("读取校区…")
            self.campuses = try await PowerAPI.nodes(token: token, level: 0, selections: [:])
            self.phase = .idle
        }
    }

    func selectCampus(_ node: PowerAPI.Node) async {
        config = store.update {
            $0.campusId = node.value; $0.campusName = node.name
            $0.buildingId = ""; $0.buildingName = ""
            $0.floorId = ""; $0.floorName = ""
            $0.roomId = ""; $0.roomName = ""
        }
        buildings = []; floors = []; rooms = []
        await withToken { token in
            self.phase = .working("读取楼栋…")
            self.buildings = try await PowerAPI.nodes(
                token: token, level: 1, selections: ["campus": node.value]
            )
            self.phase = .idle
        }
    }

    func selectBuilding(_ node: PowerAPI.Node) async {
        config = store.update {
            $0.buildingId = node.value; $0.buildingName = node.name
            $0.floorId = ""; $0.floorName = ""
            $0.roomId = ""; $0.roomName = ""
        }
        floors = []; rooms = []
        await withToken { token in
            self.phase = .working("读取楼层…")
            self.floors = try await PowerAPI.nodes(
                token: token, level: 2,
                selections: ["campus": self.config.campusId, "building": node.value]
            )
            self.phase = .idle
        }
    }

    func selectFloor(_ node: PowerAPI.Node) async {
        config = store.update {
            $0.floorId = node.value; $0.floorName = node.name
            $0.roomId = ""; $0.roomName = ""
        }
        rooms = []
        await withToken { token in
            self.phase = .working("读取房间…")
            self.rooms = try await PowerAPI.nodes(
                token: token, level: 3,
                selections: [
                    "campus": self.config.campusId,
                    "building": self.config.buildingId,
                    "floor": node.value,
                ]
            )
            self.phase = .idle
        }
    }

    func selectRoom(_ node: PowerAPI.Node) async {
        config = store.update {
            $0.roomId = node.value; $0.roomName = node.name
        }
        await readMeter()
    }

    // MARK: - 读表

    private static var reading = false
    private static var lastAutoAttempt = Date.distantPast

    static func shouldRefresh(lastRead: Int64, now: Date) -> Bool {
        let age = now.timeIntervalSince1970 - Double(lastRead) / 1000
        return lastRead <= 0 || age >= 3600 || age < 0
    }

    func refreshIfDue(now: Date = Date()) async {
        guard !isWorking, !Self.reading else { return }
        config = store.load()
        history = historyStore.load()
        guard config.bound, Self.shouldRefresh(lastRead: config.meterAt, now: now),
              now.timeIntervalSince(Self.lastAutoAttempt) >= 3600 else { return }
        Self.lastAutoAttempt = now
        await readMeter()
    }

    func readMeter() async {
        guard !Self.reading, !isWorking else { return }
        Self.reading = true
        defer { Self.reading = false }
        guard config.bound else {
            phase = .failed("先把校区、楼栋、楼层、房间选完")
            return
        }
        // 房间必须用服务端返回的 value，手填房间号会命中另一个设备
        let campus = config.campusId
        let building = config.buildingId
        let floor = config.floorId
        let room = config.roomId

        await withToken { token in
            self.phase = .working("正在读表…")
            let meter = try await PowerAPI.meter(
                token: token, campus: campus, building: building,
                floor: floor, room: room
            )
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            self.config = self.store.update {
                $0.battery = meter.battery
                $0.deviceName = meter.deviceName
                $0.deviceCode = meter.deviceCode
                $0.meterAt = now
            }
            // 记一条历史：平台只给「此刻余额」，趋势只能靠这些点相减
            if let reading = PowerTrend.parseReading(meter.battery) {
                self.history = self.historyStore.append(
                    kwh: reading, at: now, deviceCode: meter.deviceCode
                )
            }
            self.phase = .idle
        }
    }

    func resetBinding() {
        config = store.update {
            $0.campusId = ""; $0.campusName = ""
            $0.buildingId = ""; $0.buildingName = ""
            $0.floorId = ""; $0.floorName = ""
            $0.roomId = ""; $0.roomName = ""
        }
        campuses = []; buildings = []; floors = []; rooms = []
        Task { await loadCampuses() }
    }

    func signOut() {
        store.clear()
        clearHistory()
        config = PowerConfig()
        campuses = []; buildings = []; floors = []; rooms = []
        phase = .idle
    }

    // MARK: - 私有

    /// 拿一个可用 token 执行操作；token 过期（401）时重登一次再试。
    private func withToken(_ body: (String) async throws -> Void) async {
        do {
            let token = try await validToken()
            try await body(token)
        } catch {
            guard Self.isAuthExpired(error) else {
                phase = .failed(Self.describe(error))
                return
            }
            // token 被顶掉或过期：用存的密码重登一次
            guard let password = Crypto.decryptOrNil(config.passwordEnc) else {
                phase = .failed("登录已过期，请重新输入密码")
                return
            }
            do {
                let session = try await PowerAPI.login(sno: config.account, password: password)
                config = store.update {
                    $0.token = session.token
                    $0.tokenAt = Int64(Date().timeIntervalSince1970 * 1000)
                }
                try await body(session.token)
            } catch {
                phase = .failed(Self.describe(error))
            }
        }
    }

    private static func isAuthExpired(_ error: Error) -> Bool {
        guard let powerError = error as? PowerAPI.PowerError else { return false }
        if case .authExpired = powerError { return true }
        return false
    }

    private func validToken() async throws -> String {
        if !config.needsLogin(), !config.token.isEmpty {
            return config.token
        }
        guard let password = Crypto.decryptOrNil(config.passwordEnc) else {
            throw PowerAPI.PowerError.message("登录已过期，请重新输入密码")
        }
        let session = try await PowerAPI.login(sno: config.account, password: password)
        config = store.update {
            $0.token = session.token
            $0.tokenAt = Int64(Date().timeIntervalSince1970 * 1000)
        }
        return session.token
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
