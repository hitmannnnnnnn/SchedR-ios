import Foundation

/// 取水（饮水机）的完整付费流程。
///
/// 与上游 `startWaterInternal` 对齐：
///   ① `water/serviceSubject/changeWithScan` — 扫码校验设备，拿到真正要用的服务主体与余额
///   ② `water/createWaterOrder`              — 下单（deviceId 就是二维码里的 cd）
///   ③ `water/waterOrderDetail`              — 轮询状态：50 完成 / 51 超时 / 53 取消
///
/// 为什么单独一层：这三步里任何一步失败都要给用户看得懂的原因，
/// 而且**下单是要花钱的**，必须能区分「没下成」和「下成了但设备没出水」。
struct WaterOrderRunner {

    struct Start: Equatable {
        var orderID: String
        var session: UJingModels.WaterSession
        /// 复用上次会话时为 true（跳过切主体）
        var reused: Bool
    }

    enum Step: String, Equatable {
        case changeSubject
        case createOrder
        case pollStatus

        var label: String {
            switch self {
            case .changeSubject: return "校验设备"
            case .createOrder: return "下单"
            case .pollStatus: return "查询状态"
            }
        }
    }

    struct Failure: LocalizedError, Equatable {
        var step: Step
        var message: String
        /// 服务端业务码（0 表示不是业务码失败）
        var code: Int

        var errorDescription: String? {
            if code == 0 { return "\(step.label)失败：\(message)" }
            return "\(step.label)失败（\(code)）：\(message)"
        }
    }

    /// 会话缓存有效期（上游同款 5 分钟）
    static let sessionTTL: TimeInterval = 300

    /// 会话是否可复用：同设备且未过期。
    static func reusable(
        _ session: UJingModels.WaterSession,
        deviceCode: String,
        at sessionAt: Date,
        now: Date = Date()
    ) -> UJingModels.WaterSession? {
        guard session.deviceCode == deviceCode else { return nil }
        guard now.timeIntervalSince(sessionAt) < sessionTTL else { return nil }
        return session
    }

    // MARK: - 执行

    /// 扫码取水：切主体（或复用）→ 下单。
    ///
    /// - Parameter cached: 上次的会话（配合 `reusable` 判断能否跳过切主体）
    func start(
        token: String,
        deviceCode: String,
        subjectID: Int,
        cached: UJingModels.WaterSession? = nil,
        api: WaterAPI = LiveWaterAPI()
    ) async throws -> Start {
        var session: UJingModels.WaterSession
        let reused = cached != nil

        if let cached {
            session = cached
        } else {
            let changed: UJingAPI.UJingResult
            do {
                changed = try await api.changeSubject(token, deviceCode)
            } catch {
                throw Failure(
                    step: .changeSubject,
                    message: (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription,
                    code: 0
                )
            }
            guard changed.ok else {
                throw Failure(
                    step: .changeSubject,
                    message: changed.message.isEmpty ? "校验失败" : changed.message,
                    code: changed.code
                )
            }
            guard var parsed = UJingModels.waterSession(changed) else {
                throw Failure(step: .changeSubject, message: "设备信息为空", code: 0)
            }
            parsed.deviceCode = deviceCode
            if parsed.subjectID.isEmpty || parsed.subjectID == "0" {
                parsed.subjectID = String(subjectID)
            }
            session = parsed
        }

        let created: UJingAPI.UJingResult
        do {
            created = try await api.createOrder(token, deviceCode, session.subjectID)
        } catch {
            throw Failure(
                step: .createOrder,
                message: (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription,
                code: 0
            )
        }
        guard created.ok else {
            throw Failure(
                step: .createOrder,
                message: created.message.isEmpty ? "下单失败" : created.message,
                code: created.code
            )
        }
        let orderID = UJingModels.waterOrderID(created)
        guard !orderID.isEmpty else {
            throw Failure(step: .createOrder, message: "服务未返回订单号", code: 0)
        }
        return Start(orderID: orderID, session: session, reused: reused)
    }

    /// 轮询订单状态，直到完成/超时/取消或次数用尽。
    ///
    /// 首帧 0.7 秒就问一次（受理瞬间通常已能查到），之后 2 秒一拍，最多 `maxPolls` 次。
    func poll(
        token: String,
        orderID: String,
        maxPolls: Int = 20,
        firstDelayNanos: UInt64 = 700_000_000,
        intervalNanos: UInt64 = 2_000_000_000,
        api: WaterAPI = LiveWaterAPI(),
        onUpdate: @MainActor (UJingModels.WaterOrderState) -> Void = { _ in }
    ) async throws -> UJingModels.WaterOrderState {
        var last = UJingModels.WaterOrderState(orderID: orderID)
        for attempt in 0..<max(maxPolls, 1) {
            let delay = attempt == 0 ? firstDelayNanos : intervalNanos
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }

            let result: UJingAPI.UJingResult
            do {
                result = try await api.orderDetail(token, orderID)
            } catch {
                throw Failure(
                    step: .pollStatus,
                    message: (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription,
                    code: 0
                )
            }
            guard result.ok else {
                throw Failure(
                    step: .pollStatus,
                    message: result.message.isEmpty ? "查询失败" : result.message,
                    code: result.code
                )
            }
            last = UJingModels.waterOrderState(result, orderID: orderID)
            await onUpdate(last)

            switch last.phase {
            case .finished, .timeout, .cancelled:
                return last
            case .running, .unknown:
                continue
            }
        }
        return last
    }
}

/// 把网络调用抽成协议，便于在没有网络的情况下测流程。
protocol WaterAPI {
    func changeSubject(_ token: String, _ deviceCode: String) async throws -> UJingAPI.UJingResult
    func createOrder(
        _ token: String, _ deviceCode: String, _ subjectID: String
    ) async throws -> UJingAPI.UJingResult
    func orderDetail(_ token: String, _ orderID: String) async throws -> UJingAPI.UJingResult
}

struct LiveWaterAPI: WaterAPI {
    func changeSubject(_ token: String, _ deviceCode: String) async throws -> UJingAPI.UJingResult {
        try await UJingAPI.waterChangeSubject(token: token, deviceCode: deviceCode)
    }

    func createOrder(
        _ token: String, _ deviceCode: String, _ subjectID: String
    ) async throws -> UJingAPI.UJingResult {
        try await UJingAPI.waterCreateOrder(
            token: token, deviceCode: deviceCode, subjectID: subjectID
        )
    }

    func orderDetail(_ token: String, _ orderID: String) async throws -> UJingAPI.UJingResult {
        try await UJingAPI.waterOrderDetail(token: token, orderID: orderID)
    }
}
