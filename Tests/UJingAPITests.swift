import XCTest
@testable import SchedR

/// U净 接口层与本地存储。
///
/// ⚠️ 这里**没有任何真实响应样本**：U净 登录需要短信验证码，我无法代收短信。
/// 所有请求构造、响应解析的断言都基于上游 `UJingApi.kt` 的代码语义，
/// 不是抓包结果。成功态能否对上服务端，要等真机联调。
final class UJingAPITests: XCTestCase {

    private var directory: URL!
    private var store: UJingStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-ujing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = UJingStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 请求头

    func testWeexHeadersIncludeDeviceFingerprint() {
        let headers = UJingAPI.headers(appCode: UJingAPI.codeShower, token: "tok", h5: false)
        XCTAssertEqual(headers["x-app-code"], "DA")
        XCTAssertEqual(headers["x-app-version"], "2.4.14")
        XCTAssertEqual(headers["x-mobile-brand"], "HUAWEI")
        XCTAssertEqual(headers["x-mobile-model"], "HBN-AL00")
        XCTAssertEqual(headers["weex-version"], "1.1.68")
        XCTAssertEqual(headers["User-Agent"], "okhttp/4.3.1")
        XCTAssertEqual(headers["Authorization"], "Bearer tok")
        XCTAssertNil(headers["Content-Type"], "Weex 通道不带 Content-Type")
    }

    func testH5HeadersAreMinimal() {
        let headers = UJingAPI.headers(appCode: UJingAPI.codeWater, token: "", h5: true)
        XCTAssertEqual(headers["x-app-code"], "CA")
        XCTAssertEqual(headers["Content-Type"], "application/json; charset=utf-8")
        XCTAssertNil(headers["x-mobile-brand"], "H5 通道不带设备指纹")
        XCTAssertNil(headers["Authorization"], "空 token 不应带 Authorization")
    }

    // MARK: - URL

    func testH5URLInsertsAppCode() {
        let url = UJingAPI.url(path: "/water/fixCode", h5: true)
        XCTAssertEqual(
            url?.absoluteString,
            "https://phoenix.ujing.online/api/v1/CA/water/fixCode"
        )
    }

    func testWeexURLKeepsPath() {
        let url = UJingAPI.url(path: "shower/user/status", h5: false)
        XCTAssertEqual(
            url?.absoluteString,
            "https://phoenix.ujing.online/api/v1/shower/user/status"
        )
    }

    // MARK: - 响应解析

    func testParseNormalEnvelope() throws {
        let body = #"{"code":0,"message":"ok","data":{"token":"abc"}}"#
        let result = try UJingAPI.parseResponse(status: 200, body: body)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.message, "ok")
        XCTAssertEqual(result.object?["token"] as? String, "abc")
    }

    func testParseArrayData() throws {
        let body = #"{"code":0,"message":"","data":[{"id":1},{"id":2}]}"#
        let result = try UJingAPI.parseResponse(status: 200, body: body)
        XCTAssertEqual(result.array?.count, 2)
    }

    func testEmptyBodyWith2xxIsSuccess() throws {
        // 上游明确：orders/cancelOrder 成功时 body 为空，不能当失败
        let result = try UJingAPI.parseResponse(status: 200, body: "")
        XCTAssertEqual(result.code, 0)
        XCTAssertTrue(result.ok)
        XCTAssertNil(result.data)
    }

    func testEmptyBodyWithErrorStatusThrows() {
        XCTAssertThrowsError(try UJingAPI.parseResponse(status: 500, body: "")) { error in
            XCTAssertEqual(error as? UJingAPI.UJingError, .emptyResponse(500))
        }
    }

    func testNonJSONWith2xxIsSuccess() throws {
        // 有些接口成功时返回纯文本/HTML 片段
        let result = try UJingAPI.parseResponse(status: 200, body: "<html>ok</html>")
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.message, "<html>ok</html>")
    }

    func testNonJSONWithErrorStatusThrows() {
        XCTAssertThrowsError(try UJingAPI.parseResponse(status: 502, body: "<html>bad</html>")) {
            error in
            XCTAssertEqual(error as? UJingAPI.UJingError, .badFormat(502))
        }
    }

    func testBusinessErrorCodeIsPreserved() throws {
        let body = #"{"code":1002,"message":"请求参数验证失败"}"#
        let result = try UJingAPI.parseResponse(status: 200, body: body)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, 1002)
        XCTAssertEqual(result.message, "请求参数验证失败")
    }

    // MARK: - 设备受理判定

    func testAcceptedSemantics() {
        let ok = UJingAPI.UJingResult(code: 0, message: "", data: nil)
        XCTAssertTrue(ok.accepted)

        let deviceOk = UJingAPI.UJingResult(
            code: 1703, message: "", data: ["errorCode": 0]
        )
        XCTAssertTrue(deviceOk.accepted, "设备接口用 1703 + errorCode=0 表示已受理")

        let deviceFail = UJingAPI.UJingResult(
            code: 1703, message: "", data: ["errorCode": 5]
        )
        XCTAssertFalse(deviceFail.accepted)

        let other = UJingAPI.UJingResult(code: 1703, message: "", data: nil)
        XCTAssertFalse(other.accepted)
    }

    // MARK: - 真实响应（2026-12-05 实测）

    /// `Tests/Fixtures/ujing_captcha_success.json` 是**真实抓包**：
    /// 2026-12-05 向 `phoenix.ujing.online/api/v1/v1/captcha` 发了一次短信验证码请求，
    /// 服务端返回 HTTP 200 + `{"code":0,"message":"success","data":null}`。
    /// 这条数据确认了：端点路径（双 v1）、AFS_SWITCH_OFF 占位符、响应信封形状。
    func testParseRealCaptchaSuccessFixture() throws {
        let bundle = Bundle(for: UJingAPITests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "ujing_captcha_success", withExtension: "json")
        )
        let body = try String(contentsOf: url, encoding: .utf8)

        let result = try UJingAPI.parseResponse(status: 200, body: body)
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.message, "success")
        XCTAssertTrue(result.ok)
        XCTAssertNil(result.data, "这个接口的 data 是 null")
    }

    // MARK: - 存储

    func testAccountRoundTrip() {
        store.updateAccount { account in
            account.token = "tok"
            account.mobile = "13800000000"
            account.nick = "小净"
            account.college = "计算机学院"
            account.balanceFen = 1234
        }
        let loaded = store.account()
        XCTAssertEqual(loaded.token, "tok")
        XCTAssertEqual(loaded.mobile, "13800000000")
        XCTAssertEqual(loaded.serviceSubjectID, UJingAPI.defaultSubjectID, "缺字段用默认主体")
        XCTAssertEqual(loaded.balanceText, "12.34 元")
        XCTAssertTrue(loaded.loggedIn)
    }

    func testLogoutClearsTokenButKeepsMobile() {
        store.updateAccount { account in
            account.token = "tok"
            account.mobile = "13800000000"
            account.balanceFen = 500
        }
        store.logout()
        let loaded = store.account()
        XCTAssertFalse(loaded.loggedIn)
        XCTAssertEqual(loaded.mobile, "13800000000", "手机号要留着方便下次登录")
        XCTAssertEqual(loaded.balanceFen, -1)
        XCTAssertEqual(loaded.balanceText, "—")
    }

    func testAccountDecodesKotlinKeys() throws {
        // 键名取自 Kotlin UJingStore.Keys
        let json = """
        {"token":"t","mobile":"138","nick":"n","userId":42,
         "serviceSubjectId":38057,"college":"c","loginAt":1700000000000,
         "balanceFen":900,"balanceAt":1700000001000}
        """
        let account = try JSONDecoder().decode(UJingAccount.self, from: Data(json.utf8))
        XCTAssertEqual(account.userID, 42)
        XCTAssertEqual(account.serviceSubjectID, 38057)
        XCTAssertEqual(account.balanceFen, 900)
        XCTAssertEqual(account.balanceText, "9.00 元")
    }

    func testFavouritesRoundTrip() {
        XCTAssertTrue(store.favourites().isEmpty)
        store.saveFavourites(["a", "b"])
        XCTAssertEqual(store.favourites(), ["a", "b"])
    }
}
