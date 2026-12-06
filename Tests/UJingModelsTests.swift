import XCTest
@testable import SchedR

/// U净 数据解析，全部用**真实响应**做样本。
///
/// 样本来源：2026-12-05 用一个真实账号登录后逐个调用接口得到，
/// 手机号等个人信息已脱敏。这是 U净 从「未验证」转为「已验证（只读）」的依据。
final class UJingModelsTests: XCTestCase {

    private func result(_ name: String) throws -> UJingAPI.UJingResult {
        let bundle = Bundle(for: UJingModelsTests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: name, withExtension: "json"),
            "测试资源缺失：\(name).json"
        )
        let data = try Data(contentsOf: url)
        let body = String(decoding: data, as: UTF8.self)
        // 走真实的解析路径，而不是直接构造结构体
        return try UJingAPI.parseResponse(status: 200, body: body)
    }

    // MARK: - 洗浴门店

    func testParseShowerStoresFromRealResponse() throws {
        let page = UJingModels.showerStores(try result("ujing_shower_stores"))

        XCTAssertFalse(page.latestStoreID.isEmpty, "真实响应里有 latestStoreId")
        XCTAssertFalse(page.stores.isEmpty)

        let first = try XCTUnwrap(page.stores.first)
        XCTAssertFalse(first.id.isEmpty)
        XCTAssertFalse(first.name.isEmpty)
        XCTAssertGreaterThanOrEqual(first.free, 0)
        XCTAssertGreaterThanOrEqual(first.busy, 0)
        XCTAssertEqual(first.serviceSubjectID, 38057)
    }

    func testShowerStoreOpenText() {
        let store = UJingModels.ShowerStore(
            id: "x", name: "示例浴", businessStart: "03:30", businessEnd: "22:30",
            free: 1, busy: 2, fault: 0, serviceSubjectID: 38057
        )
        XCTAssertEqual(store.openText, "03:30-22:30")

        var blank = store
        blank.businessStart = ""
        XCTAssertEqual(blank.openText, "", "缺时间时不要拼出「-22:30」这种")
    }

    // MARK: - 洗浴状态

    func testParseShowerStatusFromRealResponse() throws {
        let status = UJingModels.showerStatus(try result("ujing_shower_status"))

        XCTAssertEqual(status.status, 0, "该账号当前未激活")
        XCTAssertEqual(status.ttl, 0)
        XCTAssertEqual(status.codeMinHours, 1)
        XCTAssertEqual(status.codeDefaultHours, 2)
        XCTAssertEqual(status.codeMaxHours, 6)
        XCTAssertFalse(status.active)
        XCTAssertEqual(status.ttlText, "")
        XCTAssertEqual(status.realtime.activated, 0)
    }

    func testShowerStatusActiveAndTTL() {
        var status = UJingModels.ShowerStatus()
        status.status = 1
        status.ttl = 3720
        XCTAssertTrue(status.active)
        XCTAssertEqual(status.ttlText, "62 分钟")

        status.status = 3
        XCTAssertFalse(status.active, "3 也是未激活")

        status.status = 1
        status.ttl = 30
        XCTAssertEqual(status.ttlText, "不到 1 分钟")
    }

    // MARK: - 饮水

    func testParseWaterFixCodeFromRealResponse() throws {
        let code = UJingModels.waterFixCode(try result("ujing_water_fixcode"))
        XCTAssertEqual(code.disable, 0)
        XCTAssertTrue(code.enabled)
        XCTAssertEqual(code.code, "", "该账号尚未设置取水码")
        XCTAssertEqual(code.displayCode, "未设置")
    }

    func testParseWaterOrdersFromRealResponse() throws {
        let orders = UJingModels.waterOrders(try result("ujing_water_orders"))

        XCTAssertEqual(orders.count, 3, "请求时 limit=3")
        let first = try XCTUnwrap(orders.first)
        XCTAssertEqual(first.storeName, "示例楼-饮水机")
        XCTAssertEqual(first.payPrice, 0.28, accuracy: 0.001)
        XCTAssertEqual(first.payModeName, "小票支付")
        XCTAssertFalse(first.createAt.isEmpty, "时间字段是 ISO 字符串")
        XCTAssertFalse(first.priceText.isEmpty)
    }

    // MARK: - 余额（真实样本）

    /// `ujing_balance.json` 是真实响应：
    /// rechargeBalance=1366、giftBalance=0、channelBalance=1366。
    /// 关键结论：**recharge + gift == channel**，channel 不是第三笔钱。
    func testParseBalanceFromRealResponse() throws {
        let balance = try XCTUnwrap(
            UJingModels.balance(try result("ujing_balance"))
        )
        XCTAssertEqual(balance.rechargeFen, 1366)
        XCTAssertEqual(balance.giftFen, 0)
        XCTAssertEqual(balance.channelFen, 1366)
        XCTAssertEqual(balance.channelFen, balance.rechargeFen + balance.giftFen,
                       "渠道余额等于充值+赠送，不是独立的一笔")
        XCTAssertEqual(balance.totalFen, 1366, "合计只算 recharge + gift")
        XCTAssertEqual(balance.totalText, "13.66 元")
    }

    func testBalanceMoneyFormatting() {
        XCTAssertEqual(UJingModels.Balance.money(0), "0.00 元")
        XCTAssertEqual(UJingModels.Balance.money(1), "0.01 元")
        XCTAssertEqual(UJingModels.Balance.money(1234), "12.34 元")
        XCTAssertEqual(UJingModels.Balance.money(-500), "0.00 元",
                       "负数按 0 显示，避免出现 -5.00 元")
    }

    func testBalanceParserReturnsNilOnError() throws {
        let failed = try UJingAPI.parseResponse(
            status: 200, body: #"{"code":1002,"message":"请求参数验证失败","data":null}"#
        )
        XCTAssertNil(UJingModels.balance(failed), "参数错了要返回 nil，不能编一个 0 元")
    }

    // MARK: - 洗衣机订单（真实样本）

    func testParseWasherOrdersFromRealResponse() throws {
        let orders = UJingModels.washerOrders(try result("ujing_washer_history"))

        XCTAssertFalse(orders.isEmpty, "该账号有历史订单")
        let first = try XCTUnwrap(orders.first)
        XCTAssertGreaterThan(first.id, 0)
        XCTAssertEqual(first.deviceTypeName, "波轮机")
        XCTAssertEqual(first.storeName, "示例苑1号楼-3楼")
        XCTAssertEqual(first.status, "50")
        XCTAssertEqual(first.statusText, "订单完成")
        XCTAssertTrue(first.finished)
        XCTAssertTrue(first.deviceText.contains("号机"))
    }

    func testWasherOrderDeviceTextHandlesMissingParts() {
        var order = UJingModels.WasherOrder(
            id: 1, deviceTypeName: "波轮机", deviceNo: "2", storeName: "示例苑",
            createAt: "", status: "50", statusRemark: "", payFlag: 1, remainTime: 0
        )
        XCTAssertEqual(order.deviceText, "示例苑 · 2 号机")

        order.storeName = ""
        XCTAssertEqual(order.deviceText, "2 号机")

        order.deviceNo = ""
        XCTAssertEqual(order.deviceText, "", "两者都空时不要拼出「 · 」")
    }

    // MARK: - 失败路径

    func testParsersReturnEmptyOnErrorEnvelope() throws {
        let failed = try UJingAPI.parseResponse(
            status: 200, body: #"{"code":1101,"message":"验证码不存在或已过期","data":null}"#
        )
        XCTAssertFalse(failed.ok)
        XCTAssertTrue(UJingModels.showerStores(failed).stores.isEmpty)
        XCTAssertTrue(UJingModels.waterOrders(failed).isEmpty)
        XCTAssertEqual(UJingModels.showerStatus(failed), UJingModels.ShowerStatus())
        XCTAssertEqual(UJingModels.waterFixCode(failed), UJingModels.WaterFixCode())
    }

    // MARK: - 昵称（平台会把手机号塞进 nickName）

    private func account(nick: String, mobile: String = "18511606327") -> UJingAccount {
        var value = UJingAccount()
        value.nick = nick
        value.mobile = mobile
        return value
    }

    /// 实测：没设昵称时服务端 `nickName` 就等于手机号 —— 不能当昵称显示
    func testNickEqualsMobileIsHidden() {
        XCTAssertEqual(account(nick: "18511606327").nickText, "")
    }

    func testPureDigitsNickIsHidden() {
        XCTAssertEqual(account(nick: "1234567").nickText, "")
    }

    func testRealNickIsShown() {
        XCTAssertEqual(account(nick: "小明").nickText, "小明")
    }

    func testEmptyNickIsHidden() {
        XCTAssertEqual(account(nick: "").nickText, "")
        XCTAssertEqual(account(nick: "   ").nickText, "")
    }

    /// 手机号不同但昵称是同一串数字时也隐藏（另一个账号的手机号）
    func testDigitsDifferingFromMobileStillHidden() {
        XCTAssertEqual(account(nick: "13800000000").nickText, "")
    }
}
