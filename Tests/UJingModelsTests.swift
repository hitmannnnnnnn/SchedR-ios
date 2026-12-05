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
            id: "x", name: "东8", businessStart: "03:30", businessEnd: "22:30",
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
        XCTAssertEqual(first.storeName, "东1-饮水机")
        XCTAssertEqual(first.payPrice, 0.28, accuracy: 0.001)
        XCTAssertEqual(first.payModeName, "小票支付")
        XCTAssertFalse(first.createAt.isEmpty, "时间字段是 ISO 字符串")
        XCTAssertFalse(first.priceText.isEmpty)
    }

    // MARK: - 余额（⚠️ 无真实样本，只测纯计算）

    /// `Balance` 的结构取自上游注释，**没有真实响应**，所以这里不构造假的响应 JSON，
    /// 只测 分→元 的换算与兜底，这些逻辑与响应形状无关。
    func testBalanceMoneyFormatting() {
        XCTAssertEqual(UJingModels.Balance.money(0), "0.00 元")
        XCTAssertEqual(UJingModels.Balance.money(1), "0.01 元")
        XCTAssertEqual(UJingModels.Balance.money(1234), "12.34 元")
        XCTAssertEqual(UJingModels.Balance.money(-500), "0.00 元",
                       "负数按 0 显示，避免出现 -5.00 元")
    }

    func testBalanceTotals() {
        var balance = UJingModels.Balance()
        balance.rechargeFen = 1000
        balance.giftFen = 250
        balance.channelFen = 0
        XCTAssertEqual(balance.totalFen, 1250)
        XCTAssertEqual(balance.totalText, "12.50 元")
        XCTAssertEqual(balance.giftText, "2.50 元")
    }

    func testBalanceParserReturnsNilOnError() throws {
        let failed = try UJingAPI.parseResponse(
            status: 200, body: #"{"code":1002,"message":"请求参数验证失败","data":null}"#
        )
        XCTAssertNil(UJingModels.balance(failed), "参数错了要返回 nil，不能编一个 0 元")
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
}
