import XCTest
@testable import SchedR

final class ClassroomQueryCacheTests: XCTestCase {
    actor Counter {
        var calls = 0
        func load(success: Bool = true) -> FreeClassroom.Page {
            calls += 1
            // 合成响应，仅验证缓存，不代表真实教室空闲。
            return FreeClassroom.Page(querySucceeded: success, sections: [
                .init(period: 1, label: "合成节次", time: "", rooms: [])])
        }
    }
    func key(campus: String = "02", date: String = "2026-12-08", account: String = "合成账号") -> ClassroomQueryCache.Key {
        .init(school: "https://example.edu", account: account, campus: campus,
              date: date, period: 0, week: 0, page: 1)
    }
    func testSelectedPeriodSetsAndTermsHaveSeparateCacheKeys() {
        var first = key()
        first.term = "合成学期甲"
        var anotherTerm = first
        anotherTerm.term = "合成学期乙"
        let otherPeriods = ClassroomQueryCache.Key(school: first.school, account: first.account,
            campus: first.campus, date: first.date, period: 14, week: first.week, page: first.page, term: first.term)
        XCTAssertNotEqual(first.digest, anotherTerm.digest)
        XCTAssertNotEqual(first.digest, otherPeriods.digest)
        let fullDay = ClassroomQueryCache.Key(school: first.school, account: first.account,
            campus: first.campus, date: first.date, period: -1, week: first.week, page: first.page, term: first.term)
        XCTAssertNotEqual(fullDay.digest, otherPeriods.digest)
    }

    func testHourCachePersistsWithoutExtendingExpiryAndCanForceRefresh() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let counter = Counter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let cache = ClassroomQueryCache(directory: directory)
        let first = try await cache.fetch(key: key(), now: start) { await counter.load() }
        let reopened = ClassroomQueryCache(directory: directory)
        let hit = try await reopened.fetch(key: key(), now: start.addingTimeInterval(3599)) { await counter.load() }
        XCTAssertEqual(first.fetchedAt, hit.fetchedAt)
        var calls = await counter.calls
        XCTAssertEqual(calls, 1)
        _ = try await reopened.fetch(key: key(), now: start.addingTimeInterval(3600)) { await counter.load() }
        _ = try await reopened.fetch(key: key(), force: true, now: start.addingTimeInterval(3601)) { await counter.load() }
        calls = await counter.calls
        XCTAssertEqual(calls, 3)
    }
    func testDifferentAccountsCampusesAndDatesDoNotShareSnapshots() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ClassroomQueryCache(directory: directory)
        let counter = Counter()
        for target in [key(), key(campus: "01"), key(date: "2026-12-09"), key(account: "另一合成账号")] {
            _ = try await cache.fetch(key: target) { await counter.load() }
        }
        let calls = await counter.calls
        XCTAssertEqual(calls, 4)
    }
    func testFailedAndEmptyResponsesAreNotCachedAndClockRollbackInvalidates() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ClassroomQueryCache(directory: directory)
        let counter = Counter()
        let now = Date()
        for _ in 0..<2 { _ = try await cache.fetch(key: key(), now: now) { await counter.load(success: false) } }
        var calls = await counter.calls
        XCTAssertEqual(calls, 2)
        _ = try await cache.fetch(key: key(), now: now) { FreeClassroom.Page(querySucceeded: true) }
        _ = try await cache.fetch(key: key(), now: now) { await counter.load() }
        _ = try await cache.fetch(key: key(), now: now.addingTimeInterval(-1)) { await counter.load() }
        calls = await counter.calls
        XCTAssertEqual(calls, 4)
    }

    func testReturningToQueriedDateReusesPreparedSnapshotWithoutLoading() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ClassroomQueryCache(directory: directory)
        let counter = Counter()
        let first = try await cache.fetchPrepared(key: key()) { await counter.load() }
        _ = try await cache.fetchPrepared(key: key(date: "2026-12-09")) { await counter.load() }
        let returned = try await cache.fetchPrepared(key: key()) { await counter.load() }
        XCTAssertEqual(first.fetchedAt, returned.fetchedAt)
        XCTAssertEqual(first.page, returned.page)
        let calls = await counter.calls
        XCTAssertEqual(calls, 2)
        var old = key()
        old.catalogRevision = 1
        XCTAssertNotEqual(old.digest, key().digest)
    }

    actor Blocker {
        var started = false
        var released = false
        func wait() async throws {
            started = true
            while !released { try await Task.sleep(for: .milliseconds(10)) }
        }
        func release() { released = true }
    }

    func testCachedDateDoesNotWaitBehindOtherDateNetworkQuery() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ClassroomQueryCache(directory: directory)
        let gate = ClassroomQueryGate()
        let counter = Counter()
        let target = key()
        _ = try await cache.fetchPrepared(key: target, gate: gate) { await counter.load() }
        let blocker = Blocker()
        let network = Task { try await gate.run { try await blocker.wait() } }
        while !(await blocker.started) { try await Task.sleep(for: .milliseconds(10)) }
        let completed = expectation(description: "缓存命中无需等待未释放的网络队列")
        let hit = Task {
            let result = try await cache.fetchPrepared(key: target, gate: gate) { await counter.load() }
            completed.fulfill()
            return result
        }
        await fulfillment(of: [completed], timeout: 2)
        await blocker.release()
        _ = try await network.value
        _ = try await hit.value
        let calls = await counter.calls
        XCTAssertEqual(calls, 1)
    }
}
