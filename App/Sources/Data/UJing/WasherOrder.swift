import Foundation

/// 洗衣下单 + 小票支付。
///
/// 与上游 `UJingViewModel` 对齐：
///   ① `devices/scanWasherCode`  — 扫机身二维码，拿 deviceId / deviceTypeId / 能否下单
///   ② `app/washer/devices/program/info` — 该设备的套餐（deviceWashModel[]）
///   ③ `orders/create`           — 下单（type=1 洗衣机）
///   ④ `payment/arguments?channel=ticketPay` — 小票余额支付：
///      `skipPay` / `jumpToQuery` 为真表示服务端直接扣款成功，不需要跳转支付
///   ⑤ `app/payment/{id}/lastPayStatus` — 轮询支付结果（status == "3" 成功）
///
/// 支付宝通道在 iOS 上不可用（没有商户 SDK/注册），所以这里只走小票余额；
/// 如果服务端返回 `orderInfo`（需要支付宝 SDK），要**明确告诉用户做不到**，
/// 而不是静默当作失败或成功。
struct WasherOrder {

    /// 扫码结果
    struct Device: Equatable {
        var deviceID: String = ""
        var deviceTypeID: Int = 0
        var storeID: String = ""
        /// 该设备当前是否允许下单
        var orderEnabled: Bool = false
        /// 不允许下单时的原因（设备在使用中/故障等）
        var reason: String = ""
    }

    /// 一个洗衣套餐
    struct Program: Identifiable, Equatable {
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

    /// 支付参数解读
    static func payOutcome(_ result: UJingAPI.UJingResult) -> PayOutcome {
        guard result.ok else {
            return .failed(code: result.code, message: result.message)
        }
        let data = result.object
        let payInfo = data?["payInfo"] as? [String: Any]
        let orderInfo = firstNonEmpty(
            string(payInfo?["orderInfo"]), string(data?["orderInfo"])
        )
        let url = firstNonEmpty(string(payInfo?["url"]), string(data?["url"]))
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
