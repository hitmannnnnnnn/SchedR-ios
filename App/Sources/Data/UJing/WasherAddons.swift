import Foundation

/// 洗衣机的「加购项」（洗衣液 / 消毒液等）与下单附加字段。
///
/// 来源：套餐里的 `additionDevices.washingPartnerFeature`，每个 feature 有
/// `key` / `name` / `options[{id,name,price}]` / `tags` / `tip`。
/// 下单时**选项 id 以 feature.key 为字段名**直接塞进请求体
/// （上游 `submitWasherStoreOrder` 就是这么拼的），不是放进数组。
enum WasherAddons {

    struct Option: Codable, Identifiable, Equatable {
        var id: Int
        var name: String
        /// 单位分
        var priceFen: Int

        var priceText: String {
            priceFen > 0 ? String(format: "%.2f 元", Double(priceFen) / 100) : "免费"
        }
    }

    struct Feature: Codable, Identifiable, Equatable {
        /// 下单时用的字段名
        var key: String
        var name: String
        var options: [Option]
        var tags: [String] = []
        var tip: String = ""

        var id: String { key }

        /// 需要额外付费的选项（价格 > 0）。
        ///
        /// 上游的 options 里常混着「不加（0 元）」这类选项；
        /// 勾选加购时应落到**真正要花钱的那一项**，否则等于没加。
        var paidOptions: [Option] { options.filter { $0.priceFen > 0 } }

        /// 勾选后的默认选项：优先第一个付费项，没有就取第一个
        var defaultPaidOption: Option? { paidOptions.first ?? options.first }
    }

    /// 从套餐 JSON 里解析加购项
    static func features(from program: [String: Any]) -> [Feature] {
        guard let devices = program["additionDevices"] as? [String: Any],
              let array = devices["washingPartnerFeature"] as? [Any] else {
            return []
        }
        return array.compactMap { element in
            guard let item = element as? [String: Any] else { return nil }
            let key = string(item["key"])
            guard !key.isEmpty else { return nil }
            let options = (item["options"] as? [Any] ?? []).compactMap { raw -> Option? in
                guard let option = raw as? [String: Any] else { return nil }
                let id = int(option["id"])
                guard id > 0 else { return nil }
                return Option(
                    id: id,
                    name: string(option["name"]),
                    priceFen: int(option["price"])
                )
            }
            guard !options.isEmpty else { return nil }
            return Feature(
                key: key,
                name: string(item["name"]).isEmpty ? key : string(item["name"]),
                options: options,
                tags: (item["tags"] as? [Any] ?? []).compactMap { $0 as? String },
                tip: string(item["tip"])
            )
        }
    }

    /// 把**勾选启用**的加购项合进下单请求体：`feature.key = optionId`
    ///
    /// `enabled` 只包含勾选的项目；没勾的完全不出现（默认不加购）。
    static func merge(
        into payload: [String: Any], selections: [String: Int]
    ) -> [String: Any] {
        var result = payload
        for (key, optionID) in selections where optionID > 0 {
            result[key] = optionID
        }
        return result
    }

    /// 加购总价（分），用于界面显示
    static func totalFen(_ features: [Feature], selections: [String: Int]) -> Int {
        features.reduce(0) { sum, feature in
            guard let picked = selections[feature.key],
                  let option = feature.options.first(where: { $0.id == picked }) else {
                return sum
            }
            return sum + option.priceFen
        }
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
}
