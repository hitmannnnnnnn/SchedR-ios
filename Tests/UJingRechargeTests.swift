import XCTest
@testable import SchedR

/// 充值：档位解析、支付判定、支付参数提取。
///
/// 三个端点与字段名来自上游已用真实响应验证过的实现：
///   · 档位 `data.list[].{id, price(分), giftAmount(分)}`
///   · 建单返回 `data.payInfo.orderInfo`
///   · 状态 `data.status == 2` 表示已支付（注意不是订单的 "3"）
final class UJingRechargeTests: XCTestCase {

    private func result(_ data: Any?) -> UJingAPI.UJingResult {
        UJingAPI.UJingResult(code: 0, message: "", data: data)
    }

    // MARK: - 档位

    func testParsesItemsAndSortsByPrice() {
        let json: [String: Any] = [
            "list": [
                ["id": 2, "price": 5000, "giftAmount": 200],
                ["id": 1, "price": 2000, "giftAmount": 0],
                ["id": 3, "price": 10000, "giftAmount": 800],
            ],
        ]
        let items = UJingRecharge.items(result(json))
        XCTAssertEqual(items.map(\.id), [1, 2, 3], "按金额从小到大")
        XCTAssertEqual(items[0].priceText, "20.00 元")
        XCTAssertEqual(items[0].titleText, "充 20.00 元")
        XCTAssertEqual(items[1].titleText, "充 50.00 元 · 送 2.00 元")
        XCTAssertEqual(items[1].totalFen, 5200)
    }

    func testSkipsItemsWithoutIDOrPrice() {
        let json: [String: Any] = [
            "list": [
                ["id": 0, "price": 100],
                ["id": 5, "price": 0],
                ["id": 6, "price": 300],
            ],
        ]
        XCTAssertEqual(UJingRecharge.items(result(json)).map(\.id), [6])
    }

    func testEmptyOnFailure() {
        let failed = UJingAPI.UJingResult(code: 1002, message: "请求参数验证失败", data: nil)
        XCTAssertTrue(UJingRecharge.items(failed).isEmpty)
    }

    // MARK: - 支付状态（2 = 已支付）

    func testPaidWhenStatusIsTwo() {
        XCTAssertTrue(UJingRecharge.paid(result(["status": "2"])))
        XCTAssertTrue(UJingRecharge.paid(result(["status": 2])))
    }

    func testNotPaidForOtherStatuses() {
        for status in ["0", "1", "3", "4"] {
            XCTAssertFalse(UJingRecharge.paid(result(["status": status])), status)
        }
    }

    /// 订单接口成功是 "3"，充值接口是 "2"——写测试钉住这个差异
    func testOrderStatusThreeIsNotRechargePaid() {
        XCTAssertFalse(UJingRecharge.paid(result(["status": "3"])))
        XCTAssertTrue(AlipayLauncher.isPaid(result(["status": "3"])))
    }

    // MARK: - 支付参数

    func testPayInfoNested() {
        let pay = UJingRecharge.payInfo(result([
            "payInfo": ["orderInfo": "app_id=1&sign=x"],
        ]))
        XCTAssertEqual(pay.orderInfo, "app_id=1&sign=x")
    }

    func testPayInfoAsString() {
        let pay = UJingRecharge.payInfo(result([
            "payInfo": #"{"orderInfo":"app_id=2"}"#,
        ]))
        XCTAssertEqual(pay.orderInfo, "app_id=2")
    }

    func testPayInfoAbsent() {
        let pay = UJingRecharge.payInfo(result(["ok": true]))
        XCTAssertTrue(pay.orderInfo.isEmpty)
        XCTAssertTrue(pay.url.isEmpty)
    }
}
