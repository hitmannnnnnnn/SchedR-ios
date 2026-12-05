import Foundation
import WebKit

/// 学习通 Cookie 桥接。
///
/// 为什么需要这一层：
///  · `WKWebView` 的 Cookie 存在自己的 `WKWebsiteDataStore` 里；
///  · `URLSession` 用的是 `HTTPCookieStorage`；
///  · **两者默认不共享**。学习通在网页里登录成功，座位/作业这些接口仍然用不上。
///
/// 所以登录完成后要把 `chaoxing.com` 域的 Cookie 复制一份到 `HTTPCookieStorage`。
/// 只复制、不改写；不落盘明文，不碰密码。
enum XuexitongCookieBridge {

    /// 需要同步的域根。子域通过后缀匹配覆盖，例如 `reserve.chaoxing.com`。
    static let domainSuffix = "chaoxing.com"

    // MARK: - 纯逻辑（可单测）

    static func isChaoxingDomain(_ domain: String) -> Bool {
        var normalized = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Cookie 域的常见写法是 ".chaoxing.com"，前导点表示「含子域」
        while normalized.hasPrefix(".") {
            normalized.removeFirst()
        }
        return normalized == domainSuffix || normalized.hasSuffix("." + domainSuffix)
    }

    static func isChaoxing(_ cookie: HTTPCookie) -> Bool {
        isChaoxingDomain(cookie.domain)
    }

    /// 过滤出「属于学习通且还没过期」的 Cookie。
    ///
    /// 不检查名称是否为空：`HTTPCookie` 本身就拒绝空名称（构造返回 nil），
    /// 从 `WKWebsiteDataStore` 取出的也一定是合法 `HTTPCookie`，
    /// 所以那个判断是永远不会命中的死分支，不加。
    static func usable(_ cookies: [HTTPCookie], now: Date = Date()) -> [HTTPCookie] {
        cookies.filter { cookie in
            guard isChaoxing(cookie) else { return false }
            if let expires = cookie.expiresDate, expires <= now { return false }
            return true
        }
    }

    /// 拼成 `Cookie` 请求头。同名 Cookie 保留后出现的那个（后写入的覆盖先写入的）。
    static func cookieHeader(_ cookies: [HTTPCookie]) -> String {
        var latest: [String: String] = [:]
        var order: [String] = []
        for cookie in cookies {
            if latest[cookie.name] == nil { order.append(cookie.name) }
            latest[cookie.name] = cookie.value
        }
        return order.compactMap { name in
            guard let value = latest[name] else { return nil }
            return "\(name)=\(value)"
        }.joined(separator: "; ")
    }

    // MARK: - 与 WebView 的同步

    /// 把网页里的学习通 Cookie 复制到 `HTTPCookieStorage`。返回复制的条数。
    @MainActor
    @discardableResult
    static func syncFromWebView(store: WKWebsiteDataStore = .default()) async -> Int {
        let all = await store.httpCookieStore.allCookies()
        let wanted = usable(all)
        guard !wanted.isEmpty else { return 0 }

        clear()
        for cookie in wanted {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        return wanted.count
    }

    /// 当前 `HTTPCookieStorage` 里可用的学习通 Cookie。
    static func currentCookies(now: Date = Date()) -> [HTTPCookie] {
        usable(HTTPCookieStorage.shared.cookies ?? [], now: now)
    }

    /// 是否已经具备调用学习通接口的条件。
    static func hasSession(now: Date = Date()) -> Bool {
        !currentCookies(now: now).isEmpty
    }

    /// 清掉本机 `HTTPCookieStorage` 里的学习通 Cookie（退出登录时用）。
    static func clear() {
        let storage = HTTPCookieStorage.shared
        for cookie in storage.cookies ?? [] where isChaoxing(cookie) {
            storage.deleteCookie(cookie)
        }
    }
}
