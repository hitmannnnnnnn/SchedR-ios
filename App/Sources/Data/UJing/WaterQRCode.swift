import Foundation

/// 饮水机二维码解析。
///
/// 与上游 `parseWaterQr` 一致：
///  · 码里带 `cd=<设备码>` 就取它；不带但整串是 20 位以上字母数字，也当设备码；
///  · `cd` 全 0 表示设备已解绑；
///  · 带 `ka` 不带 `cd` 说明扫到的是水卡码，应到水卡管理里绑定。
enum WaterQRCode {

    enum Failure: LocalizedError, Equatable {
        case cardCode
        case missingDevice
        case unbound

        var errorDescription: String? {
            switch self {
            case .cardCode: return "这是水卡二维码，请到水卡管理里完成绑定"
            case .missingDevice: return "此设备暂未开通，请联系商家"
            case .unbound: return "此设备已解绑，请先在官方 App 绑定"
            }
        }
    }

    /// 从二维码原文里取设备码与 moduleId
    static func parse(_ raw: String) -> Result<(deviceCode: String, moduleID: String), Failure> {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.missingDevice) }

        // 水卡码：带 ka 且没有 cd
        if text.lowercased().contains("ka"), !text.lowercased().contains("cd=") {
            return .failure(.cardCode)
        }

        var params: [String: String] = [:]
        // 注意：不能用 split(maxSplits:)，它默认省略空子串，
        // 对 "?cd=xxx" 这种以 ? 开头的码会返回单元素数组，取 [1] 直接越界崩溃。
        let query: String
        if let mark = text.firstIndex(of: "?") {
            query = String(text[text.index(after: mark)...])
        } else {
            query = text
        }
        for segment in query.split(separator: "&") {
            let parts = segment.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                params[String(parts[0])] = String(parts[1])
            }
        }

        var deviceCode = params["cd"] ?? ""
        if deviceCode.isEmpty,
           text.count >= 20,
           text.allSatisfy({ $0.isLetter || $0.isNumber }) {
            deviceCode = text
        }
        guard !deviceCode.isEmpty else { return .failure(.missingDevice) }
        if deviceCode.allSatisfy({ $0 == "0" }) { return .failure(.unbound) }

        return .success((deviceCode, params["moduleId"] ?? "7"))
    }
}
