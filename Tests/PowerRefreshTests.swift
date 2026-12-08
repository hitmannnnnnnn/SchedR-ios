import XCTest
@testable import SchedR

@MainActor
final class PowerRefreshTests: XCTestCase {
    func testHourBoundaryAndMissingOrFutureReading() {
        // 合成时钟，仅验证刷新时机，不代表真实电费读数。
        let start: Int64 = 1_800_000_000_000
        XCTAssertFalse(PowerModel.shouldRefresh(lastRead: start, now: Date(timeIntervalSince1970: Double(start) / 1000 + 3599)))
        XCTAssertTrue(PowerModel.shouldRefresh(lastRead: start, now: Date(timeIntervalSince1970: Double(start) / 1000 + 3600)))
        XCTAssertTrue(PowerModel.shouldRefresh(lastRead: 0, now: Date()))
        XCTAssertTrue(PowerModel.shouldRefresh(lastRead: start, now: Date(timeIntervalSince1970: Double(start) / 1000 - 1)))
    }
}
