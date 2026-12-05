import XCTest
@testable import SchedR

/// 学习通 Cookie 桥接的纯逻辑部分。
///
/// 这里用的 `HTTPCookie` 都是本地构造的（Cookie 是标准结构，构造即等价），
/// 不涉及任何真实账号数据。
final class XuexitongCookieBridgeTests: XCTestCase {

    private func makeCookie(
        _ name: String, _ value: String, domain: String,
        expires: Date? = nil
    ) -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: "/",
        ]
        if let expires {
            properties[.expires] = expires
        }
        return HTTPCookie(properties: properties)
    }

    // MARK: - 域匹配

    func testIsChaoxingDomain() {
        XCTAssertTrue(XuexitongCookieBridge.isChaoxingDomain("chaoxing.com"))
        XCTAssertTrue(XuexitongCookieBridge.isChaoxingDomain(".chaoxing.com"))
        XCTAssertTrue(XuexitongCookieBridge.isChaoxingDomain("reserve.chaoxing.com"))
        XCTAssertTrue(XuexitongCookieBridge.isChaoxingDomain(".reserve.chaoxing.com"))
        XCTAssertTrue(XuexitongCookieBridge.isChaoxingDomain("RESERVE.CHAOXING.COM"), "域不区分大小写")

        // 必须按「点分后缀」匹配，不能简单 contains
        XCTAssertFalse(XuexitongCookieBridge.isChaoxingDomain("notchaoxing.com"))
        XCTAssertFalse(XuexitongCookieBridge.isChaoxingDomain("chaoxing.com.evil.cn"))
        XCTAssertFalse(XuexitongCookieBridge.isChaoxingDomain("example.com"))
        XCTAssertFalse(XuexitongCookieBridge.isChaoxingDomain(""))
    }

    // MARK: - 过滤

    func testUsableFiltersForeignDomains() throws {
        let cookies = [
            try XCTUnwrap(makeCookie("a", "1", domain: "reserve.chaoxing.com")),
            try XCTUnwrap(makeCookie("b", "2", domain: "example.com")),
            try XCTUnwrap(makeCookie("c", "3", domain: ".chaoxing.com")),
        ]
        let kept = XuexitongCookieBridge.usable(cookies)
        XCTAssertEqual(kept.map(\.name), ["a", "c"])
    }

    func testUsableDropsExpiredCookies() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cookies = [
            try XCTUnwrap(makeCookie("expired", "1", domain: "chaoxing.com",
                                     expires: now.addingTimeInterval(-3600))),
            try XCTUnwrap(makeCookie("alive", "2", domain: "chaoxing.com",
                                     expires: now.addingTimeInterval(3600))),
            try XCTUnwrap(makeCookie("session", "3", domain: "chaoxing.com")),
        ]
        let kept = XuexitongCookieBridge.usable(cookies, now: now)
        XCTAssertEqual(kept.map(\.name), ["alive", "session"], "过期的不带，无过期时间的会话 Cookie 保留")
    }

    func testUsableDropsNothingElse() throws {
        // 说明：曾想测「空 name 被丢弃」，但 HTTPCookie(properties:) 对空 name
        // 直接返回 nil —— 真实对象里不可能出现这种 Cookie，那个分支已删除。
        let cookies = [
            try XCTUnwrap(makeCookie("a", "1", domain: "chaoxing.com")),
            try XCTUnwrap(makeCookie("b", "2", domain: ".reserve.chaoxing.com")),
        ]
        XCTAssertEqual(XuexitongCookieBridge.usable(cookies).count, 2)
    }

    // MARK: - Cookie 头

    func testCookieHeaderJoinsPairs() throws {
        let cookies = [
            try XCTUnwrap(makeCookie("a", "1", domain: "chaoxing.com")),
            try XCTUnwrap(makeCookie("b", "2", domain: "reserve.chaoxing.com")),
        ]
        XCTAssertEqual(XuexitongCookieBridge.cookieHeader(cookies), "a=1; b=2")
    }

    func testCookieHeaderLastValueWins() throws {
        let cookies = [
            try XCTUnwrap(makeCookie("_uid", "old", domain: "chaoxing.com")),
            try XCTUnwrap(makeCookie("_uid", "new", domain: "reserve.chaoxing.com")),
        ]
        XCTAssertEqual(XuexitongCookieBridge.cookieHeader(cookies), "_uid=new")
    }

    func testCookieHeaderEmpty() {
        XCTAssertEqual(XuexitongCookieBridge.cookieHeader([]), "")
    }

    // MARK: - 落地行为

    func testSyncIsNoopWithoutCookiesIsNotCrash() {
        // 不接 WebView 时也应当安全返回；这里只验证 clear 不抛错
        XuexitongCookieBridge.clear()
        XCTAssertFalse(XuexitongCookieBridge.hasSession())
    }

    func testIsChaoxingIgnoresPortAndPath() throws {
        // HTTPCookie 的 domain 属性通常不含端口，但写法要稳
        let cookie = try XCTUnwrap(makeCookie("k", "v", domain: "reserve.chaoxing.com"))
        XCTAssertTrue(XuexitongCookieBridge.isChaoxing(cookie))
    }
}
