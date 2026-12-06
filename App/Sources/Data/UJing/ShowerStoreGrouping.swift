import Foundation

/// 澡堂列表的分组与排序（纯逻辑，便于测试）。
///
/// 45 个澡堂平铺一列没法用，必须能按楼栋/区片分组，并且**按数字大小**排
/// （字符串排序会把 西 10 排到 西 2 前面）。
///
/// 名字形如「东 8-2-1」「北 4-1」「西 7-2」：
///   首字 = 区片（东/西/南/北/中），后面是若干段数字。
enum ShowerStoreGrouping {

    struct Section: Identifiable, Equatable {
        var id: String
        var title: String
        var stores: [UJingModels.ShowerStore]
    }

    /// 区片显示顺序：按校园习惯 东 → 西 → 南 → 北 → 中，其余排在最后
    static let areaOrder = ["东", "西", "南", "北", "中"]

    /// 取区片（名字第一个字符；认不出就用「其他」）
    static func area(of name: String) -> String {
        guard let first = name.first else { return "其他" }
        let text = String(first)
        return areaOrder.contains(text) ? text : "其他"
    }

    /// 把名字里的数字段抠出来，用于按大小排序
    ///
    /// 「东 8-2-1」→ [8, 2, 1]；「北 4-1」→ [4, 1]
    static func numbers(in name: String) -> [Int] {
        var result: [Int] = []
        var current = ""
        for character in name {
            if character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                if let value = Int(current) { result.append(value) }
                current = ""
            }
        }
        if !current.isEmpty, let value = Int(current) { result.append(value) }
        return result
    }

    /// 数字段逐个比较（缺的段按 0），相同则退回名字比较
    static func isOrdered(
        _ lhs: UJingModels.ShowerStore, _ rhs: UJingModels.ShowerStore
    ) -> Bool {
        let a = numbers(in: lhs.name)
        let b = numbers(in: rhs.name)
        let count = max(a.count, b.count)
        for index in 0..<count {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x < y }
        }
        return lhs.name < rhs.name
    }

    /// 分组 + 组内按数字排序
    static func sections(_ stores: [UJingModels.ShowerStore]) -> [Section] {
        var buckets: [String: [UJingModels.ShowerStore]] = [:]
        for store in stores {
            buckets[area(of: store.name), default: []].append(store)
        }

        var ordered: [Section] = []
        for key in areaOrder where buckets[key] != nil {
            ordered.append(
                Section(id: key, title: key, stores: buckets[key]!.sorted(by: isOrdered))
            )
        }
        if let rest = buckets["其他"] {
            ordered.append(Section(id: "其他", title: "其他", stores: rest.sorted(by: isOrdered)))
        }
        return ordered
    }

    /// 空闲数文案：接口给 -1 表示未知
    static func freeText(_ store: UJingModels.ShowerStore) -> String {
        store.free >= 0 ? "空闲 \(store.free)" : "空闲未知"
    }
}
