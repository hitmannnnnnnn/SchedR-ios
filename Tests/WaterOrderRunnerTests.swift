import XCTest
@testable import SchedR

/// 取水流程：会话复用、三步失败语义、轮询终止条件。
///
/// 这条链路会真的花钱，所以「哪一步失败」必须精确 —— 用假 API 把每条分支都跑一遍。
final class WaterOrderRunnerTests: XCTestCase {

    // MARK: - 假 API

    private final class FakeAPI: WaterAPI {
        var changeResult: UJingAPI.UJingResult
        var createResult: UJingAPI.UJingResult
        var detailResults: [UJingAPI.UJingResult]
        var changeError: Error?
        var createError: Error?
        var detailError: Error?

        var changeCalls = 0
        var createCalls = 0
        var detailCalls = 0
        var lastSubjectID = ""

        init(
            change: UJingAPI.UJingResult = .init(code: 0, message: "", data: nil),
            create: UJingAPI.UJingResult = .init(code: 0, message: "", data: nil),
            details: [UJingAPI.UJingResult] = []
        ) {
            changeResult = change
            createResult = create
            detailResults = details
        }

        func changeSubject(_ token: String, _ deviceCode: String) async throws -> UJingAPI.UJingResult {
            changeCalls += 1
            if let changeError { throw changeError }
            return changeResult
        }

        func createOrder(
            _ token: String, _ deviceCode: String, _ subjectID: String
        ) async throws -> UJingAPI.UJingResult {
            createCalls += 1
            lastSubjectID = subjectID
            if let createError { throw createError }
            return createResult
        }

        func orderDetail(_ token: String, _ orderID: String) async throws -> UJingAPI.UJingResult {
            detailCalls += 1
            if let detailError { throw detailError }
            let index = min(detailCalls - 1, detailResults.count - 1)
            return detailResults.isEmpty
                ? UJingAPI.UJingResult(code: 0, message: "", data: ["orderStatus": 10])
                : detailResults[max(index, 0)]
        }
    }

    private func session(_ device: String = "dev-1", subject: String = "38057") -> UJingModels.WaterSession {
        UJingModels.WaterSession(
            deviceCode: device, subjectID: subject, subjectName: "天津工业大学",
            balanceFen: 1366, forceSmartCard: false
        )
    }

    // MARK: - 会话复用

    func testReusableWithinTTLAndSameDevice() {
        let cached = session()
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNotNil(
            WaterOrderRunner.reusable(cached, deviceCode: "dev-1", at: now, now: now.addingTimeInterval(60)),
            "同一台设备 1 分钟后应可复用"
        )
    }

    func testNotReusableAfterTTL() {
        let cached = session()
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(
            WaterOrderRunner.reusable(
                cached, deviceCode: "dev-1", at: now, now: now.addingTimeInterval(301)
            ),
            "超过 5 分钟应重新切主体"
        )
    }

    func testNotReusableForOtherDevice() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(
            WaterOrderRunner.reusable(session(), deviceCode: "dev-2", at: now, now: now),
            "换一台设备必须重新校验"
        )
    }

    // MARK: - 下单

    func testStartWithoutCacheSwitchesSubjectThenCreates() async throws {
        let api = FakeAPI(
            change: .init(code: 0, message: "", data: [
                "newServiceSubjectId": 38057,
                "newServiceSubjectName": "天津工业大学",
                "balance": 1366,
                "waterForceSmartCard": 0,
            ]),
            create: .init(code: 0, message: "", data: ["orderId": "ord-9"])
        )
        let start = try await WaterOrderRunner().start(
            token: "t", deviceCode: "dev-1", subjectID: 38057, api: api
        )
        XCTAssertEqual(api.changeCalls, 1)
        XCTAssertEqual(api.createCalls, 1)
        XCTAssertEqual(start.orderID, "ord-9")
        XCTAssertFalse(start.reused)
        XCTAssertEqual(start.session.balanceFen, 1366)
        XCTAssertEqual(api.lastSubjectID, "38057", "下单要用服务端返回的主体")
    }

    func testStartWithCacheSkipsChange() async throws {
        let api = FakeAPI(create: .init(code: 0, message: "", data: ["orderId": "ord-1"]))
        let start = try await WaterOrderRunner().start(
            token: "t", deviceCode: "dev-1", subjectID: 38057, cached: session(), api: api
        )
        XCTAssertEqual(api.changeCalls, 0, "有缓存时不该再切主体")
        XCTAssertTrue(start.reused)
    }

    func testChangeFailureReportsBusinessCode() async {
        let api = FakeAPI(change: .init(code: 1701, message: "设备不存在", data: nil))
        do {
            _ = try await WaterOrderRunner().start(
                token: "t", deviceCode: "dev-1", subjectID: 38057, api: api
            )
            XCTFail("应当抛错")
        } catch let failure as WaterOrderRunner.Failure {
            XCTAssertEqual(failure.step, .changeSubject)
            XCTAssertEqual(failure.code, 1701)
            XCTAssertTrue(failure.errorDescription?.contains("设备不存在") == true)
            XCTAssertEqual(api.createCalls, 0, "校验失败就不能下单，不能花钱")
        } catch {
            XCTFail("错误类型不对：\(error)")
        }
    }

    func testCreateFailureIsSeparateStep() async {
        let api = FakeAPI(create: .init(code: 2317, message: "余额不足", data: nil))
        do {
            _ = try await WaterOrderRunner().start(
                token: "t", deviceCode: "dev-1", subjectID: 38057, cached: session(), api: api
            )
            XCTFail("应当抛错")
        } catch let failure as WaterOrderRunner.Failure {
            XCTAssertEqual(failure.step, .createOrder)
            XCTAssertEqual(failure.code, 2317)
            XCTAssertTrue(failure.errorDescription?.contains("余额不足") == true)
        } catch {
            XCTFail("错误类型不对：\(error)")
        }
    }

    func testMissingOrderIDFails() async {
        let api = FakeAPI(create: .init(code: 0, message: "", data: [:]))
        do {
            _ = try await WaterOrderRunner().start(
                token: "t", deviceCode: "dev-1", subjectID: 38057, cached: session(), api: api
            )
            XCTFail("没有订单号必须报错")
        } catch let failure as WaterOrderRunner.Failure {
            XCTAssertEqual(failure.step, .createOrder)
            XCTAssertTrue(failure.errorDescription?.contains("订单号") == true)
        } catch {
            XCTFail("错误类型不对：\(error)")
        }
    }

    // MARK: - 轮询

    func testPollStopsOnFinished() async throws {
        let api = FakeAPI(details: [
            .init(code: 0, message: "", data: ["orderStatus": 10]),
            .init(code: 0, message: "", data: ["orderStatus": 50]),
        ])
        let state = try await WaterOrderRunner().poll(
            token: "t", orderID: "o1", maxPolls: 5,
            firstDelayNanos: 0, intervalNanos: 0, api: api
        )
        XCTAssertEqual(state.phase, .finished)
        XCTAssertEqual(api.detailCalls, 2, "拿到完成就该停，不要继续打服务端")
    }

    func testPollStopsOnTimeoutAndCancel() async throws {
        let timeout = FakeAPI(details: [.init(code: 0, message: "", data: ["orderStatus": 51])])
        let s1 = try await WaterOrderRunner().poll(
            token: "t", orderID: "o1", maxPolls: 5,
            firstDelayNanos: 0, intervalNanos: 0, api: timeout
        )
        XCTAssertEqual(s1.phase, .timeout)

        let cancel = FakeAPI(details: [.init(code: 0, message: "", data: ["orderStatus": 53])])
        let s2 = try await WaterOrderRunner().poll(
            token: "t", orderID: "o2", maxPolls: 5,
            firstDelayNanos: 0, intervalNanos: 0, api: cancel
        )
        XCTAssertEqual(s2.phase, .cancelled)
    }

    func testPollGivesUpAfterMaxPolls() async throws {
        let api = FakeAPI(details: [.init(code: 0, message: "", data: ["orderStatus": 10])])
        let state = try await WaterOrderRunner().poll(
            token: "t", orderID: "o1", maxPolls: 3,
            firstDelayNanos: 0, intervalNanos: 0, api: api
        )
        XCTAssertEqual(api.detailCalls, 3)
        XCTAssertEqual(state.phase, .running, "拍完仍在运行就如实返回运行中")
    }

    func testPollStatusFailureSurfaces() async {
        let api = FakeAPI(details: [])
        api.detailError = UJingAPI.UJingError.message("网络断了", code: -1)
        do {
            _ = try await WaterOrderRunner().poll(
                token: "t", orderID: "o1", maxPolls: 2,
                firstDelayNanos: 0, intervalNanos: 0, api: api
            )
            XCTFail("应当抛错")
        } catch let failure as WaterOrderRunner.Failure {
            XCTAssertEqual(failure.step, .pollStatus)
            XCTAssertTrue(failure.errorDescription?.contains("网络断了") == true)
        } catch {
            XCTFail("错误类型不对：\(error)")
        }
    }
}
