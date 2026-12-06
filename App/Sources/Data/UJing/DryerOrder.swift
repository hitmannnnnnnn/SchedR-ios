import Foundation

/// 吹风机（付费）：扫码 → 选机位 → 选档位 → 下单 → 支付参数。
///
/// ## 为什么这里只有 HTTP 一半
///
/// 吹风机真正「启动」要靠蓝牙把服务端下发的指令帧写进机柜
/// （`controlBox/devices/startWash` 在**未支付**时返回 `data:null`）。
/// 也就是说：没有支付成功，蓝牙帧根本拿不到，写了也没有意义。
///
/// 而吹风机的支付通道上游只走 `channel=alipay`：
/// 服务端返回 `orderInfo`（支付宝签名串），必须由支付宝 SDK 拉起收银台。
/// iOS 上没有商户注册与 SDK，**这一步无法完成**。
///
/// 所以当前实现到「下单 + 取支付参数」为止，并把结果如实分成三类：
/// 直接扣款成功 / 需要支付宝（做不到）/ 业务失败。
/// 蓝牙端口等支付这条路打通后再做（否则是写不出去的代码）。
struct DryerOrder {

    /// 扫码结果
    struct Hub: Equatable {
        /// 真实的机柜 hubDeviceId（32 位）
        var hubDeviceID: String = ""
        var orderEnabled: Bool = false
        var reason: String = ""
        /// 1=空闲 3=使用中（扫码响应里偶尔带）
        var status: Int = 0
    }

    /// 机柜下的一个子设备（左/右）
    struct Unit: Identifiable, Equatable {
        var id: String
        var name: String
        /// 1=空闲 3=使用中
        var status: Int = 0
        var index: Int = 1

        var idle: Bool { status == 1 }
        var statusText: String {
            switch status {
            case 1: return "空闲"
            case 3: return "使用中"
            default: return "状态 \(status)"
            }
        }
    }

    /// 一个档位（价格标签）
    struct PriceTag: Identifiable, Equatable {
        var id: Int
        var name: String
        /// 单位分
        var priceFen: Int
        var minutes: Int = 0

        var priceText: String {
            String(format: "%.2f 元", Double(priceFen) / 100)
        }
    }

    enum Step: String, Equatable {
        case scan
        case devices
        case models
        case createOrder
        case pay

        var label: String {
            switch self {
            case .scan: return "扫码"
            case .devices: return "读取机位"
            case .models: return "读取档位"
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

    enum PayOutcome: Equatable {
        case paid
        case needsAlipay(orderInfo: String, url: String)
        case failed(code: Int, message: String)
    }

    // MARK: - 解析

    static func hub(_ result: UJingAPI.UJingResult) -> Hub? {
        guard result.ok, let data = result.object else { return nil }
        let deviceID = string(data["deviceId"])
        guard !deviceID.isEmpty else { return nil }
        return Hub(
            hubDeviceID: deviceID,
            orderEnabled: bool(data["createOrderEnabled"]),
            reason: string(data["reason"]),
            status: int(data["status"])
        )
    }

    /// 机柜子设备列表。上游只在 `data.devices[]` / `data.subDevices[]`
    /// 这类数组里给；这里两种键都试，取第一个非空。
    static func units(_ result: UJingAPI.UJingResult) -> [Unit] {
        guard result.ok, let data = result.object else { return [] }
        let array = (data["devices"] as? [Any])
            ?? (data["subDevices"] as? [Any])
            ?? (data["deviceList"] as? [Any])
            ?? []
        return array.enumerated().compactMap { index, element in
            guard let item = element as? [String: Any] else { return nil }
            let id = firstNonEmpty(
                string(item["subDeviceId"]), string(item["deviceId"]), string(item["id"])
            )
            guard !id.isEmpty else { return nil }
            return Unit(
                id: id,
                name: firstNonEmpty(string(item["name"]), "机位 \(index + 1)"),
                status: int(item["status"]),
                index: int(item["deviceIndex"], fallback: index + 1)
            )
        }
    }

    /// 档位列表。上游：`data.workModels[]`，选中项 id 作为 `hubPriceTagId`。
    /// 返回里 `workModelId` 是默认档位。
    static func priceTags(_ result: UJingAPI.UJingResult) -> (tags: [PriceTag], defaultID: Int) {
        guard result.ok, let data = result.object else { return ([], 0) }
        let array = (data["workModels"] as? [Any]) ?? []
        let tags: [PriceTag] = array.compactMap { element in
            guard let item = element as? [String: Any] else { return nil }
            let id = int(item["id"])
            guard id > 0 else { return nil }
            return PriceTag(
                id: id,
                name: firstNonEmpty(string(item["name"]), "档位 \(id)"),
                priceFen: int(item["price"]),
                minutes: int(item["time"])
            )
        }
        return (tags, int(data["workModelId"]))
    }

    /// 下单请求体（字段名与上游逐字一致）
    static func createPayload(
        hubDeviceID: String, unit: Unit, priceTagID: Int
    ) -> [String: Any] {
        [
            "hubDeviceId": hubDeviceID,
            "subDeviceId": unit.id,
            "hubDeviceModelId": 1,
            "hubPriceTagId": priceTagID,
        ]
    }

    static func orderID(_ result: UJingAPI.UJingResult) -> String {
        guard let data = result.object else { return "" }
        let first = string(data["orderId"])
        return first.isEmpty ? string(data["id"]) : first
    }

    static func payOutcome(_ result: UJingAPI.UJingResult) -> PayOutcome {
        guard result.ok else {
            return .failed(code: result.code, message: result.message)
        }
        let data = result.object
        let payInfo = data?["payInfo"] as? [String: Any]
        let orderInfo = firstNonEmpty(string(payInfo?["orderInfo"]), string(data?["orderInfo"]))
        let url = firstNonEmpty(string(payInfo?["url"]), string(data?["url"]))
        let skip = bool(data?["skipPay"]) || bool(data?["jumpToQuery"])

        if !orderInfo.isEmpty || !url.isEmpty {
            return .needsAlipay(orderInfo: orderInfo, url: url)
        }
        if skip { return .paid }
        return .failed(code: result.code, message: "支付未返回结果")
    }

    // MARK: - 小工具

    private static func string(_ any: Any?) -> String {
        if let text = any as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    private static func int(_ any: Any?, fallback: Int = 0) -> Int {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String, let value = Int(text) { return value }
        return fallback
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
