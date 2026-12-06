import Foundation

/// 店铺小票充值（余额充值）的模型与解析。
///
/// 三个端点（上游 `UJingApi` 里已用真实响应验证过）：
///   · `GET app/bill/recharge/itemV2`       → 档位列表，单位【分】
///   · `POST bill/recharge/create`          → 建单，返回 payInfo
///   · `GET bill/rechargeOrder/lastStatus`  → 支付状态，`status == 2` 表示已支付
enum UJingRecharge {

    /// 一个充值档位
    struct Item: Identifiable, Equatable {
        var id: Int
        /// 需支付金额（分）
        var priceFen: Int
        /// 赠送金额（分）
        var giftFen: Int

        var priceText: String { String(format: "%.2f 元", Double(priceFen) / 100) }
        var giftText: String { String(format: "%.2f 元", Double(giftFen) / 100) }
        /// 「充 50.00 元 · 送 2.00 元」
        var titleText: String {
            giftFen > 0 ? "充 \(priceText) · 送 \(giftText)" : "充 \(priceText)"
        }
        /// 到账总额（分）
        var totalFen: Int { priceFen + giftFen }
    }

    /// 解析档位列表
    static func items(_ result: UJingAPI.UJingResult) -> [Item] {
        guard result.ok, let data = result.object else { return [] }
        let list = (data["list"] as? [Any]) ?? (data["data"] as? [Any]) ?? []
        return list.compactMap { element in
            guard let item = element as? [String: Any] else { return nil }
            let id = int(item["id"])
            let price = int(item["price"])
            guard id > 0, price > 0 else { return nil }
            return Item(id: id, priceFen: price, giftFen: int(item["giftAmount"]))
        }
        .sorted { $0.priceFen < $1.priceFen }
    }

    /// 充值单的支付是否成功（`status == 2`，注意与订单的 "3" 不同）
    static func paid(_ result: UJingAPI.UJingResult) -> Bool {
        guard result.ok, let data = result.object else { return false }
        let status = (data["status"] as? String)
            ?? (data["status"] as? NSNumber)?.stringValue
            ?? ""
        return status == "2"
    }

    /// 从建单响应里取支付宝支付信息（结构与洗衣机一致：data.payInfo.orderInfo）
    static func payInfo(_ result: UJingAPI.UJingResult) -> (orderInfo: String, url: String) {
        guard result.ok else { return ("", "") }
        let data = result.object
        var payInfo = data?["payInfo"] as? [String: Any]
        if payInfo == nil, let text = data?["payInfo"] as? String {
            payInfo = WasherOrder.jsonObject(text)
        }
        let orderInfo = firstNonEmpty(
            string(payInfo?["orderInfo"]),
            string(data?["orderInfo"]),
            string(data?["orderStr"])
        )
        let url = firstNonEmpty(string(payInfo?["url"]), string(data?["url"]))
        return (orderInfo, url)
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

    private static func firstNonEmpty(_ values: String...) -> String {
        values.first { !$0.isEmpty } ?? ""
    }
}
