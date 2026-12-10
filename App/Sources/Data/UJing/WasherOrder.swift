import Foundation

/// 洗衣下单与支付结果的解析。
///
/// 流程（与上游 `startWasher` / `payWasher` 对齐）：
///   ① `app/washer/scan`           → 设备 id / 能否下单
///   ② `app/washer/devices/program/info` → 套餐与加购项
///   ③ `orders/create`             → 订单号
///   ④ `payment/arguments?channel=alipay` → 支付宝支付参数
///   ⑤ `app/payment/{id}/lastPayStatus`   → 支付结果（status == 3 成功）
///
/// 洗衣机在平台上只支持支付宝；本文件只做解析/拼装，不决定界面。
struct WasherOrder {

    /// 扫码结果
    struct Device: Codable, Equatable {
        var deviceID: String = ""
        var deviceTypeID: Int = 0
        var storeID: String = ""
        /// 该设备当前是否允许下单
        var orderEnabled: Bool = false
        /// 不允许下单时的原因（设备在使用中/故障等）
        var reason: String = ""
    }

    /// 一个洗衣套餐
    struct Program: Codable, Identifiable, Equatable {
        var id: Int64
        var name: String
        /// 单价（分）
        var priceFen: Int
        /// 时长（分钟）
        var minutes: Int
        var desc: String = ""
        /// 加购项（洗衣液 / 消毒液等）
        var addons: [WasherAddons.Feature] = []

        var priceText: String {
            String(format: "%.2f 元", Double(priceFen) / 100)
        }
    }

    /// 支付结果
    enum PayOutcome: Equatable {
        /// 服务端直接扣款成功（skipPay / jumpToQuery）
        case paid
        /// 需要跳转支付宝 —— iOS 无法完成
        case needsAlipay(orderInfo: String, url: String)
        /// 余额不足之类，服务端给了业务码
        case failed(code: Int, message: String)
    }

    enum Step: String, Equatable {
        case scan
        case programs
        case createOrder
        case pay

        var label: String {
            switch self {
            case .scan: return "扫码"
            case .programs: return "读取套餐"
            case .createOrder: return "下单"
            case .pay: return "支付"
            }
        }
    }

    struct Failure: LocalizedError, Equatable {
        var step: Step
        var message: String
        var code: Int

        var errorDescription: String? {
            if code == 0 { return "\(step.label)失败：\(message)" }
            return "\(step.label)失败（\(code)）：\(message)"
        }
    }

    // MARK: - 解析

    static func device(_ result: UJingAPI.UJingResult) -> Device? {
        guard result.ok, let data = result.object else { return nil }
        guard let payload = data["result"] as? [String: Any] else { return nil }
        return Device(
            deviceID: string(payload["deviceId"]),
            deviceTypeID: int(payload["deviceTypeId"]),
            storeID: string(payload["storeId"]),
            orderEnabled: bool(payload["createOrderEnabled"]),
            reason: string(payload["reason"])
        )
    }

    /// 从套餐响应里找门店 id（扫码响应有时不给 storeId，下单却需要）
    static func storeID(_ result: UJingAPI.UJingResult) -> String {
        guard result.ok, let data = result.object else { return "" }
        let direct = firstNonEmpty(
            string(data["storeId"]), string(data["storeID"])
        )
        if !direct.isEmpty { return direct }
        if let device = data["device"] as? [String: Any] {
            let nested = firstNonEmpty(string(device["storeId"]), string(device["storeID"]))
            if !nested.isEmpty { return nested }
        }
        if let store = data["store"] as? [String: Any] {
            let nested = firstNonEmpty(string(store["id"]), string(store["storeId"]))
            if !nested.isEmpty { return nested }
        }
        return ""
    }

    static func programs(_ result: UJingAPI.UJingResult) -> [Program] {
        guard result.ok, let data = result.object,
              let array = data["deviceWashModel"] as? [Any] else { return [] }
        return array.compactMap { element in
            guard let item = element as? [String: Any] else { return nil }
            // hide == 1 的套餐不展示（上游同款）
            if int(item["hide"]) == 1 { return nil }
            let id = int64(item["workModelId"])
            let name = string(item["workModelName"])
            guard id > 0, !name.isEmpty else { return nil }
            return Program(
                id: id,
                name: name,
                priceFen: int(item["basePrice"]),
                minutes: int(item["time"]),
                desc: string(item["description"]),
                addons: WasherAddons.features(from: item)
            )
        }
    }

    /// 下单请求体（字段名与上游逐字一致）
    static func createPayload(
        device: Device, program: Program
    ) -> [String: Any] {
        [
            "type": 1,
            "deviceTypeId": device.deviceTypeID,
            "deviceId": device.deviceID,
            "deviceWashModelId": program.id,
            "storeId": device.storeID,
        ]
    }

    /// 下单返回的订单号（`orderId` 或 `id`）
    static func orderID(_ result: UJingAPI.UJingResult) -> String {
        guard let data = result.object else { return "" }
        let first = string(data["orderId"])
        return first.isEmpty ? string(data["id"]) : first
    }

    /// 一个可用的支付渠道
    struct PayChannel: Identifiable, Equatable {
        var channel: String
        var name: String
        var branchType: Int = 0
        var needUpgrade: Bool = false
        var id: String { "\(channel)|\(branchType)" }
    }

    /// 从 `payment/methods` 的响应里解析渠道。
    ///
    /// 兼容上游 UJingViewModel 使用的 data.channels，保留旧格式兼容。
    /// 尚无本轮真实渠道响应，合成测试不作为抓包；解析失败不补渠道。
    static func payChannels(_ result: UJingAPI.UJingResult) -> [PayChannel] {
        guard result.ok, let data = result.data else { return [] }
        let array: [Any]
        if let list = data as? [Any] {
            array = list
        } else if let object = data as? [String: Any] {
            array = (object["channels"] as? [Any])
                ?? (object["list"] as? [Any])
                ?? (object["methods"] as? [Any])
                ?? (object["paymentMethods"] as? [Any])
                ?? []
        } else {
            array = []
        }
        return array.compactMap { element in
            guard let item = element as? [String: Any] else { return nil }
            let channel = firstNonEmpty(
                string(item["channel"]), string(item["code"]),
                string(item["payChannel"]), string(item["type"])
            )
            guard !channel.isEmpty else { return nil }
            let name = firstNonEmpty(
                string(item["name"]), string(item["title"]), string(item["channelName"])
            )
            return PayChannel(channel: channel, name: name.isEmpty ? channel : name,
                              branchType: int(item["branchType"]), needUpgrade: bool(item["needUpgrade"]))
        }
    }

    /// 只保留服务端实际返回且无需升级的支付宝渠道，直达授权链接通道优先。
    static func alipayChannels(_ channels: [PayChannel]) -> [PayChannel] {
        channels.filter { !$0.needUpgrade && ["alipayf2f", "alipay"].contains($0.channel.lowercased()) }
            .sorted { lhs, rhs in
                lhs.channel.lowercased() == "alipayf2f" && rhs.channel.lowercased() != "alipayf2f"
            }
    }

    /// 支付参数解读
    static func payOutcome(_ result: UJingAPI.UJingResult) -> PayOutcome {
        guard result.ok else {
            return .failed(code: result.code, message: result.message)
        }
        let data = result.object
        // 真实结构是 data.payInfo.orderInfo；少数版本把 payInfo 直接给成 JSON 字符串
        var payInfo = data?["payInfo"] as? [String: Any]
        if payInfo == nil, let text = data?["payInfo"] as? String,
           let parsed = jsonObject(text) {
            payInfo = parsed
        }
        let orderInfo = firstNonEmpty(
            string(payInfo?["orderInfo"]),
            string(data?["orderInfo"]),
            string(data?["orderStr"]),
            string(payInfo?["orderStr"])
        )
        let url = firstNonEmpty(
            string(payInfo?["url"]), string(data?["url"]), string(data?["payUrl"])
        )
        let skip = bool(data?["skipPay"]) || bool(data?["jumpToQuery"])

        if skip && orderInfo.isEmpty && url.isEmpty { return .paid }
        if !orderInfo.isEmpty || !url.isEmpty {
            return .needsAlipay(orderInfo: orderInfo, url: url)
        }
        return skip ? .paid : .failed(code: result.code, message: "支付未返回结果")
    }

    /// 支付是否已成功（lastPayStatus 的 data.status == "3"）
    static func paidFromStatus(_ result: UJingAPI.UJingResult) -> Bool {
        guard result.ok, let data = result.object else { return false }
        return string(data["status"]) == "3"
    }

    // MARK: - 小工具

    /// 把支付参数整体描述成一行文本（仅用于白屏时反馈，不含任何凭据以外的处理）
    static func describe(_ result: UJingAPI.UJingResult) -> String {
        guard let data = result.data else { return "code=\(result.code) message=\(result.message)" }
        if let text = data as? String { return text }
        if let object = data as? [String: Any],
           let encoded = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
           let json = String(data: encoded, encoding: .utf8) {
            return json
        }
        return "\(data)"
    }

    /// 把 JSON 字符串解析成字典（payInfo 有时是字符串）
    static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func string(_ any: Any?) -> String {
        if let text = any as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    private static func int(_ any: Any?) -> Int {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String, let value = Int(text) { return value }
        return 0
    }

    private static func int64(_ any: Any?) -> Int64 {
        if let number = any as? NSNumber { return number.int64Value }
        if let text = any as? String, let value = Int64(text) { return value }
        return 0
    }

    private static func bool(_ any: Any?) -> Bool {
        if let value = any as? Bool { return value }
        if let number = any as? NSNumber { return number.boolValue }
        if let text = any as? String { return text == "true" || text == "1" }
        return false
    }

    private static func firstNonEmpty(_ values: String...) -> String {
        values.first { !$0.isEmpty } ?? ""
    }
}
