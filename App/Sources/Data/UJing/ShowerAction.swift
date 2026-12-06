import Foundation

/// 洗浴：设用水码 → 选浴室 → 激活（按小时计费）→ 取消。
///
/// 与上游 `UJingViewModel` 对齐的三条硬规则（都是上游实战撞出来的）：
///   · `activateTime` 单位是**秒**（小时 × 3600），传 hours 会报 2030301；
///   · 取消**必须**带 `storeId`，否则同样报 2030301；
///   · 用水码只传 **6 位**，服务端返回补齐的 8 位；
///   · 激活返回 2030223 表示「已经是激活状态」，应按成功处理。
///
/// 单独成层的原因和取水一样：这些是**花钱**的操作，失败必须能说清是哪一步。
enum ShowerAction {

    enum Step: String, Equatable {
        case setCode
        case activate
        case cancel
        case fetchStatus

        var label: String {
            switch self {
            case .setCode: return "设置用水码"
            case .activate: return "激活"
            case .cancel: return "取消"
            case .fetchStatus: return "查询状态"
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

    /// 服务端「已经处于激活状态」的业务码
    static let alreadyActiveCode = 2030223

    /// 用水码必须是 6 位数字
    static func validateCode(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count == 6, trimmed.allSatisfy(\.isNumber) else { return nil }
        return trimmed
    }

    /// 小时数夹到服务端给的范围（默认 1...6）
    static func clampHours(
        _ hours: Int, min: Int = 1, max: Int = 6
    ) -> Int {
        Swift.max(min, Swift.min(max, hours))
    }

    /// 激活请求体（纯函数，便于测试；字段名与上游逐字一致）
    static func activatePayload(
        subjectID: Int, storeID: String, code8: String, hours: Int
    ) -> [String: Any] {
        [
            "serviceSubjectId": subjectID,
            "storeId": storeID,
            "code": code8,
            "activateTime": hours * 3600,
            "force": 1,
        ]
    }

    static func cancelPayload(
        subjectID: Int, storeID: String, code8: String
    ) -> [String: Any] {
        [
            "serviceSubjectId": subjectID,
            "storeId": storeID,
            "code": code8,
        ]
    }

    /// 能否激活：需要 8 位用水码 + 已选浴室
    static func canActivate(code8: String, storeID: String) -> Bool {
        !code8.isEmpty && !storeID.isEmpty
    }

    /// 激活结果解读
    static func describeActivate(_ result: UJingAPI.UJingResult, hours: Int) -> (ok: Bool, text: String) {
        if result.code == alreadyActiveCode {
            return (true, "该用水码已处于激活状态")
        }
        if result.ok {
            return (true, "已激活 \(hours) 小时")
        }
        return (false, result.message.isEmpty ? "激活失败（\(result.code)）" : result.message)
    }
}

/// 洗浴接口注入点（便于无网络测试）
protocol ShowerAPI {
    func fetchStatus(_ token: String, _ subjectID: Int) async throws -> UJingAPI.UJingResult
    func setCode(_ token: String, _ subjectID: Int, _ code6: String, update: Bool) async throws -> UJingAPI.UJingResult
    func activate(
        _ token: String, _ subjectID: Int, _ storeID: String, _ code8: String, _ hours: Int
    ) async throws -> UJingAPI.UJingResult
    func cancel(
        _ token: String, _ subjectID: Int, _ storeID: String, _ code8: String
    ) async throws -> UJingAPI.UJingResult
}

struct LiveShowerAPI: ShowerAPI {
    func fetchStatus(_ token: String, _ subjectID: Int) async throws -> UJingAPI.UJingResult {
        try await UJingAPI.showerUserStatus(token: token, subjectID: subjectID)
    }

    func setCode(
        _ token: String, _ subjectID: Int, _ code6: String, update: Bool
    ) async throws -> UJingAPI.UJingResult {
        try await UJingAPI.showerCodeSet(
            token: token, subjectID: subjectID, code6: code6, update: update
        )
    }

    func activate(
        _ token: String, _ subjectID: Int, _ storeID: String, _ code8: String, _ hours: Int
    ) async throws -> UJingAPI.UJingResult {
        try await UJingAPI.showerActivate(
            token: token, subjectID: subjectID, storeID: storeID, code8: code8, hours: hours
        )
    }

    func cancel(
        _ token: String, _ subjectID: Int, _ storeID: String, _ code8: String
    ) async throws -> UJingAPI.UJingResult {
        try await UJingAPI.showerCancel(
            token: token, subjectID: subjectID, storeID: storeID, code8: code8
        )
    }
}
