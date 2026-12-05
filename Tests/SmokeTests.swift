import XCTest
@testable import SchedR

/// Phase 0 冒烟测试：确认测试 target 能编译、能链到主 target。
final class SmokeTests: XCTestCase {
    func testBundleLoads() {
        XCTAssertNotNil(Bundle(for: RootViewProbe.self))
    }
}

/// 仅用于取 bundle 的锚点类型。
final class RootViewProbe {}
