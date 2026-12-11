import Foundation
import CoreFoundation

/// U净 各接口的数据模型与解析。
///
/// 结构**来自真实响应**（2026-12-05 用一个真实账号登录后逐个调用得到，
/// 脱敏后存为 `Tests/Fixtures/ujing_*.json`），不是从代码推测的。
enum UJingModels {

    // MARK: - 洗浴门店

    struct ShowerStore: Hashable, Identifiable {
        var id: String
        var name: String
        var businessStart: String
        var businessEnd: String
        var free: Int
        var busy: Int
        var fault: Int
        var serviceSubjectID: Int

        var openText: String {
            if businessStart.isEmpty || businessEnd.isEmpty { return "" }
            return "\(businessStart)-\(businessEnd)"
        }
    }

    struct ShowerStoresPage: Equatable {
        var latestStoreID: String
        var stores: [ShowerStore]

        static let empty = ShowerStoresPage(latestStoreID: "", stores: [])
    }

    // MARK: - 洗浴状态

    struct ShowerRealtime: Equatable {
        var activated: Int = 0
        var storeID: String = ""
        var busy: Int = 0
        var free: Int = 0
        var fault: Int = 0
    }

    struct ShowerStatus: Equatable {
        var deviceID: String = ""
        /// 0/3 表示未激活
        var status: Int = 0
        /// 剩余秒数
        var ttl: Int = 0
        var orderID: Int64 = 0
        var storeName: String = ""
        var realtime = ShowerRealtime()
        var codeMinHours: Int = 1
        var codeDefaultHours: Int = 2
        var codeMaxHours: Int = 6
        /// 是否强制刷卡（非 0 表示要刷卡才能用）
        var forceSmartCard: Int = 0
        var smartCardAccount: String = ""

        var active: Bool { status != 0 && status != 3 }

        /// 剩余时间的可读文案
        var ttlText: String {
            guard ttl > 0 else { return "" }
            let minutes = ttl / 60
            if minutes < 1 { return "不到 1 分钟" }
            return "\(minutes) 分钟"
        }
    }

    // MARK: - 饮水

    struct WaterFixCode: Equatable {
        /// 非 0 表示取水码被停用
        var disable: Int = 0
        var code: String = ""

        var enabled: Bool { disable == 0 }
        var displayCode: String { code.isEmpty ? "未设置" : code }
    }

    struct WaterOrder: Hashable, Identifiable {
        var id: Int64
        var storeName: String
        /// 实付金额（元）
        var payPrice: Double
        var payMode: Int
        var payModeName: String
        var no: String
        var createAt: String
        var paidAt: String
        var payFlag: Int

        var priceText: String { String(format: "%.2f 元", payPrice) }

        /// 下单时间（本地时区，`2026-12-02 17:55`）
        var createAtText: String { UJingModels.displayTime(createAt) }
        /// 支付时间；没支付时为空
        var paidAtText: String { UJingModels.displayTime(paidAt) }
    }

    /// 把接口给的 ISO 时间（`2026-12-02T09:55:02Z`，UTC）转成本地可读文本。
    ///
    /// 之前直接把原始串显示出来，界面上是「2026-12-02T09:55:02Z」——
    /// 既有字母 T/Z，又比本地时间早 8 小时。
    static func displayTime(
        _ raw: String,
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: text)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: text)
        }
        // 没有时区后缀的「2026-12-02T09:55:02」也按本地时间兜底
        if date == nil {
            let fallback = DateFormatter()
            fallback.locale = Locale(identifier: "en_US_POSIX")
            fallback.timeZone = timeZone
            fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            date = fallback.date(from: text)
        }
        guard let parsed = date else {
            // 实在解析不了就去掉字母，至少别把 T/Z 摆给用户
            return text
                .replacingOccurrences(of: "T", with: " ")
                .replacingOccurrences(of: "Z", with: "")
                .trimmingCharacters(in: .whitespaces)
        }

        let out = DateFormatter()
        out.locale = Locale(identifier: "en_US_POSIX")
        out.timeZone = timeZone
        out.dateFormat = "yyyy-MM-dd HH:mm"
        return out.string(from: parsed)
    }

    // MARK: - 解析

    static func showerStores(_ result: UJingAPI.UJingResult) -> ShowerStoresPage {
        guard result.ok, let data = result.object else { return .empty }
        let latest = (data["latestStoreId"] as? String) ?? ""
        let raw = (data["stores"] as? [Any]) ?? []

        var stores: [ShowerStore] = []
        stores.reserveCapacity(raw.count)
        for case let item as [String: Any] in raw {
            guard let id = item["id"] as? String, !id.isEmpty else { continue }
            stores.append(
                ShowerStore(
                    id: id,
                    name: (item["name"] as? String) ?? "",
                    businessStart: (item["businessStartTime"] as? String) ?? "",
                    businessEnd: (item["businessEndTime"] as? String) ?? "",
                    free: int(item["free"]),
                    busy: int(item["busy"]),
                    fault: int(item["fault"]),
                    serviceSubjectID: int(item["serviceSubjectId"])
                )
            )
        }
        return ShowerStoresPage(latestStoreID: latest, stores: stores)
    }

    static func showerStatus(_ result: UJingAPI.UJingResult) -> ShowerStatus {
        guard result.ok, let data = result.object else { return ShowerStatus() }
        var status = ShowerStatus()
        status.deviceID = (data["deviceId"] as? String) ?? ""
        status.status = int(data["status"])
        status.ttl = int(data["ttl"])
        status.orderID = Int64((data["orderId"] as? NSNumber)?.int64Value ?? 0)
        status.storeName = (data["storeName"] as? String) ?? ""
        status.codeMinHours = int(data["codeMinHours"], fallback: 1)
        status.codeDefaultHours = int(data["codeDefaultHours"], fallback: 2)
        status.codeMaxHours = int(data["codeMaxHours"], fallback: 6)
        status.forceSmartCard = int(data["showerForceSmartCard"])
        status.smartCardAccount = (data["showerForceSmartCardAccount"] as? String) ?? ""

        if let realtime = data["storeRealtime"] as? [String: Any] {
            status.realtime = ShowerRealtime(
                activated: int(realtime["activated"]),
                storeID: (realtime["storeId"] as? String) ?? "",
                busy: int(realtime["busy"]),
                free: int(realtime["free"]),
                fault: int(realtime["fault"])
            )
        }
        return status
    }

    static func waterFixCode(_ result: UJingAPI.UJingResult) -> WaterFixCode {
        guard result.ok, let data = result.object else { return WaterFixCode() }
        return WaterFixCode(
            disable: int(data["disable"]),
            code: (data["fixCode"] as? String) ?? ""
        )
    }

    /// 订单列表的 `data` 是**顶层数组**，不是对象。
    static func waterOrders(_ result: UJingAPI.UJingResult) -> [WaterOrder] {
        guard result.ok, let list = result.array else { return [] }
        var orders: [WaterOrder] = []
        orders.reserveCapacity(list.count)
        for case let item as [String: Any] in list {
            guard let id = (item["id"] as? NSNumber)?.int64Value else { continue }
            orders.append(
                WaterOrder(
                    id: id,
                    storeName: (item["storeName"] as? String) ?? "",
                    payPrice: (item["payPrice"] as? NSNumber)?.doubleValue ?? 0,
                    payMode: int(item["payMode"]),
                    payModeName: (item["payModeName"] as? String) ?? "",
                    no: (item["no"] as? String) ?? "",
                    createAt: (item["createAt"] as? String) ?? "",
                    paidAt: (item["paidAt"] as? String) ?? "",
                    payFlag: int(item["payFlag"])
                )
            )
        }
        return orders
    }

    // MARK: - 饮水下单

    /// 扫码切主体后的会话信息（上游 `water/serviceSubject/changeWithScan` 的 data）
    struct WaterSession: Equatable {
        /// 设备码（二维码里的 cd）
        var deviceCode: String = ""
        /// 切完之后要用的服务主体
        var subjectID: String = ""
        var subjectName: String = ""
        /// 余额（分）；-1 表示服务端没给
        var balanceFen: Int64 = -1
        /// 一卡通模式：机器上刷卡才出水
        var forceSmartCard: Bool = false
    }

    /// 取水订单状态。
    ///
    /// 上游注释：orderStatus 50 完成 / 51 超时 / 53 取消。
    struct WaterOrderState: Equatable {
        enum Phase: Equatable {
            case running
            case finished
            case timeout
            case cancelled
            case unknown
        }

        var orderID: String = ""
        var rawStatus: Int = 0
        var message: String = ""

        var phase: Phase {
            switch rawStatus {
            case 50: return .finished
            case 51: return .timeout
            case 53: return .cancelled
            default: return rawStatus == 0 ? .unknown : .running
            }
        }
    }

    static func waterSession(_ result: UJingAPI.UJingResult) -> WaterSession? {
        guard result.ok, let data = result.data as? [String: Any] else { return nil }
        let subject = string(data["newServiceSubjectId"])
        return WaterSession(
            deviceCode: string(data["cd"]),
            // 有的返回是数字、有的是字符串，统一成字符串
            subjectID: subject.isEmpty ? "0" : subject,
            subjectName: string(data["newServiceSubjectName"]),
            balanceFen: int64Optional(data["balance"]),
            forceSmartCard: int(data["waterForceSmartCard"]) == 1
        )
    }

    static func waterOrderState(_ result: UJingAPI.UJingResult, orderID: String) -> WaterOrderState {
        var state = WaterOrderState(orderID: orderID)
        state.message = result.message
        guard let data = result.data as? [String: Any] else { return state }
        state.rawStatus = int(data["orderStatus"])
        if state.message.isEmpty { state.message = string(data["orderStatusName"]) }
        return state
    }

    /// 下单成功时从 data 里取订单号
    static func waterOrderID(_ result: UJingAPI.UJingResult) -> String {
        guard let data = result.data as? [String: Any] else { return "" }
        return string(data["orderId"])
    }

    // MARK: - 余额

    /// 账户余额，三个字段单位都是**分**。
    ///
    /// ★ 真实数据（`ujing_balance.json`）证明了字段之间的关系：
    ///   `rechargeBalance=1366`、`giftBalance=0`、`channelBalance=1366`，
    ///   即 **recharge + gift == channel**。
    ///   `channelBalance` 是「该渠道可见的总额」，不是第三笔钱 ——
    ///   早先按三者相加会算出 2732 分（27.32 元），正好是真实余额的两倍。
    struct Balance: Equatable {
        /// 充值余额（分）
        var rechargeFen: Int64 = 0
        /// 赠送余额（分）
        var giftFen: Int64 = 0
        /// 渠道余额（分）—— 与 recharge+gift 相等，仅作参考，不参与合计
        var channelFen: Int64 = 0

        /// 实际可用总额（分）
        var totalFen: Int64 { rechargeFen + giftFen }

        var totalText: String { Self.money(totalFen) }
        var rechargeText: String { Self.money(rechargeFen) }
        var giftText: String { Self.money(giftFen) }
        var channelText: String { Self.money(channelFen) }

        /// 分 → 元。负数按 0 显示，避免出现「-0.50 元」这种吓人的东西
        static func money(_ fen: Int64) -> String {
            let safe = max(fen, 0)
            return String(format: "%.2f 元", Double(safe) / 100.0)
        }
    }

    static func balance(_ result: UJingAPI.UJingResult) -> Balance? {
        guard result.ok, let data = result.object else { return nil }
        // 缺失或非法金额不能作为零余额显示。
        func amount(_ value: Any?) -> Int64? {
            if let number = value as? NSNumber {
                guard CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite,
                      number.doubleValue.rounded() == number.doubleValue,
                      let parsed = Int64(number.stringValue), parsed >= 0 else { return nil }
                return parsed
            }
            if let text = value as? String, let parsed = Int64(text), parsed >= 0 { return parsed }
            return nil
        }
        guard let recharge = amount(data["rechargeBalance"]),
              let gift = amount(data["giftBalance"]),
              let channel = amount(data["channelBalance"]) else { return nil }
        var balance = Balance()
        balance.rechargeFen = recharge
        balance.giftFen = gift
        balance.channelFen = channel
        return balance
    }

    // MARK: - 洗衣机订单

    /// 洗衣机 / 烘干机的历史订单。
    ///
    /// 字段来自真实响应 `ujing_washer_history.json`（该账号有 10 条已完成订单）。
    struct WasherOrder: Hashable, Identifiable {
        var id: Int64
        /// 「波轮机」「滚筒机」等
        var deviceTypeName: String
        var deviceNo: String
        var storeName: String
        /// ISO 时间字符串
        var createAt: String
        /// 50 完成 / 51 超时 / 53 取消（与饮水订单同一套状态码）
        var status: String
        var statusRemark: String
        var payFlag: Int
        /// 剩余秒数（进行中的订单才有意义）
        var remainTime: Int

        var finished: Bool { status == "50" }
        /// 下单时间（本地时区，`2026-12-02 17:55`）
        var createAtText: String { UJingModels.displayTime(createAt) }
        var statusText: String { statusRemark.isEmpty ? status : statusRemark }

        /// 「示例苑1号楼-3楼 · 2 号机」
        var deviceText: String {
            let machine = deviceNo.isEmpty ? "" : "\(deviceNo) 号机"
            if storeName.isEmpty { return machine }
            if machine.isEmpty { return storeName }
            return "\(storeName) · \(machine)"
        }
    }

    /// 订单历史的 `data` 是**顶层数组**。
    static func washerOrders(_ result: UJingAPI.UJingResult) -> [WasherOrder] {
        guard result.ok, let list = result.array else { return [] }
        var orders: [WasherOrder] = []
        orders.reserveCapacity(list.count)
        for case let item as [String: Any] in list {
            guard let id = (item["orderId"] as? NSNumber)?.int64Value else { continue }
            orders.append(
                WasherOrder(
                    id: id,
                    deviceTypeName: (item["deviceTypeName"] as? String) ?? "",
                    deviceNo: (item["deviceNo"] as? String) ?? "",
                    storeName: (item["storeName"] as? String) ?? "",
                    createAt: (item["createAt"] as? String) ?? "",
                    status: (item["status"] as? String) ?? "",
                    statusRemark: (item["statusRemark"] as? String) ?? "",
                    payFlag: int(item["payFlag"]),
                    remainTime: int(item["remainTime"])
                )
            )
        }
        return orders
    }

    // MARK: - 充值档位

    // MARK: - 私有

    private static func int64Optional(_ any: Any?) -> Int64 {
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s) { return v }
        return -1
    }

    /// 取字符串（数字也给成字符串，避免 "38057" 与 38057 互相踩）
    private static func string(_ any: Any?) -> String {
        if let text = any as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    private static func int64(_ any: Any?) -> Int64 {
        if let number = any as? NSNumber { return number.int64Value }
        if let text = any as? String, let value = Int64(text) { return value }
        return 0
    }

    private static func int(_ any: Any?, fallback: Int = 0) -> Int {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String, let value = Int(text) { return value }
        return fallback
    }
}
