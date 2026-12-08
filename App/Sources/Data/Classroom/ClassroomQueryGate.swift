import Foundation

/// 同时只执行一次教室查询；等待者取消后不进入Python串行队列。
actor ClassroomQueryGate {
    static let shared = ClassroomQueryGate()
    private var running = false

    func run<Value: Sendable>(_ operation: @Sendable () async throws -> Value) async throws -> Value {
        while running {
            try await Task.sleep(for: .milliseconds(40))
        }
        try Task.checkCancellation()
        running = true
        defer { running = false }
        return try await operation()
    }
}
