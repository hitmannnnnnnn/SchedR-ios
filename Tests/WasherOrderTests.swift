import XCTest
@testable import TGYou

/// 洗衣下单：扫码解析、套餐解析、下单请求体、支付结果判定。
///
/// 重点是**支付结果的三分类**：直接扣款成功 / 需要支付宝（iOS 做不到）/
/// 业务失败。三者混淆就会让用户以为「下单了但没扣钱」或相反。
final class WasherOrderTests: XCTestCase {

    // MARK: - 扫码

    func testParsesScanResult() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "result": [
                "deviceId": "dev-1",
                "deviceTypeId": 12,
                "storeId": "store-9",
                "createOrderEnabled": true,
                "reason": "",
            ],
        ])
        let device = WasherOrder.device(result)
        XCTAssertEqual(device?.deviceID, "dev-1")
        XCTAssertEqual(device?.deviceTypeID, 12)
        XCTAssertEqual(device?.storeID, "store-9")
        XCTAssertEqual(device?.orderEnabled, true)
    }

    func testScanDisabledCarriesReason() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "result": [
                "deviceId": "dev-2",
                "createOrderEnabled": false,
                "reason": "设备使用中",
            ],
        ])
        XCTAssertEqual(WasherOrder.device(result)?.orderEnabled, false)
        XCTAssertEqual(WasherOrder.device(result)?.reason, "设备使用中")
    }

    func testScanFailureReturnsNil() {
        XCTAssertNil(WasherOrder.device(UJingAPI.UJingResult(code: 500, message: "boom", data: nil)))
        XCTAssertNil(WasherOrder.device(UJingAPI.UJingResult(code: 0, message: "", data: [:])))
    }

    // MARK: - 套餐

    func testParsesProgramsAndSkipsHidden() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "deviceWashModel": [
                ["workModelId": 101, "workModelName": "标准洗", "basePrice": 300, "time": 40],
                ["workModelId": 102, "workModelName": "隐藏套餐", "basePrice": 100, "hide": 1],
                ["workModelId": 0, "workModelName": "无 id"],
            ],
        ])
        let programs = WasherOrder.programs(result)
        XCTAssertEqual(programs.count, 1, "hide=1 与缺 id 的都应被过滤")
        XCTAssertEqual(programs[0].name, "标准洗")
        XCTAssertEqual(programs[0].priceFen, 300)
        XCTAssertEqual(programs[0].priceText, "3.00 元")
    }

    // MARK: - 下单请求体

    func testCreatePayloadMatchesUpstreamFields() {
        var device = WasherOrder.Device()
        device.deviceID = "dev-1"
        device.deviceTypeID = 12
        device.storeID = "store-9"
        let program = WasherOrder.Program(id: 101, name: "标准洗", priceFen: 300, minutes: 40)

        let payload = WasherOrder.createPayload(device: device, program: program)
        XCTAssertEqual(payload["type"] as? Int, 1, "1 = 洗衣机")
        XCTAssertEqual(payload["deviceTypeId"] as? Int, 12)
        XCTAssertEqual(payload["deviceId"] as? String, "dev-1")
        XCTAssertEqual(payload["deviceWashModelId"] as? Int64, 101)
        XCTAssertEqual(payload["storeId"] as? String, "store-9")
    }

    func testOrderIDFallsBackToID() {
        let a = UJingAPI.UJingResult(code: 0, message: "", data: ["orderId": "o1"])
        XCTAssertEqual(WasherOrder.orderID(a), "o1")
        let b = UJingAPI.UJingResult(code: 0, message: "", data: ["id": "o2"])
        XCTAssertEqual(WasherOrder.orderID(b), "o2")
        XCTAssertEqual(WasherOrder.orderID(UJingAPI.UJingResult(code: 0, message: "", data: [:])), "")
    }

    // MARK: - 支付结果判定

    func testSkipPayMeansPaid() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: ["skipPay": true])
        XCTAssertEqual(WasherOrder.payOutcome(result), .paid)
    }

    func testJumpToQueryMeansPaid() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: ["jumpToQuery": true])
        XCTAssertEqual(WasherOrder.payOutcome(result), .paid)
    }

    func testOrderInfoMeansNeedsAlipay() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "payInfo": ["orderInfo": "alipay_signed_string"],
        ])
        let outcome = WasherOrder.payOutcome(result)
        guard case .needsAlipay(let orderInfo, _) = outcome else {
            return XCTFail("应判为需要支付宝，实际：\(outcome)")
        }
        XCTAssertEqual(orderInfo, "alipay_signed_string")
    }

    func testBusinessFailureKeepsCodeAndMessage() {
        let result = UJingAPI.UJingResult(code: 2317, message: "小票余额不足", data: nil)
        guard case .failed(let code, let message) = WasherOrder.payOutcome(result) else {
            return XCTFail("应判为业务失败")
        }
        XCTAssertEqual(code, 2317)
        XCTAssertEqual(message, "小票余额不足")
    }

    /// 成功但没有 skipPay 也没有支付参数：不能当作已支付
    func testEmptySuccessIsNotPaid() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [:])
        guard case .failed = WasherOrder.payOutcome(result) else {
            return XCTFail("空结果不能当作支付成功")
        }
    }

    func testPaidStatusNeedsStringThree() {
        XCTAssertTrue(WasherOrder.paidFromStatus(
            UJingAPI.UJingResult(code: 0, message: "", data: ["status": "3"])
        ))
        XCTAssertFalse(WasherOrder.paidFromStatus(
            UJingAPI.UJingResult(code: 0, message: "", data: ["status": "1"])
        ))
        XCTAssertFalse(WasherOrder.paidFromStatus(
            UJingAPI.UJingResult(code: 0, message: "", data: [:])
        ))
    }

    // MARK: - 加购项（洗衣液 / 消毒液）

    private let programWithAddons: [String: Any] = [
        "workModelId": 101,
        "workModelName": "标准洗",
        "basePrice": 300,
        "time": 40,
        "additionDevices": [
            "washingPartnerFeature": [
                [
                    "key": "detergentId",
                    "name": "洗衣液",
                    "options": [
                        ["id": 11, "name": "不加", "price": 0],
                        ["id": 12, "name": "加一袋", "price": 100],
                    ],
                ],
                [
                    "key": "disinfectantId",
                    "name": "消毒液",
                    "options": [["id": 21, "name": "加一份", "price": 150]],
                ],
            ],
        ],
    ]

    func testParsesAddonFeatures() {
        let features = WasherAddons.features(from: programWithAddons)
        XCTAssertEqual(features.count, 2)
        XCTAssertEqual(features[0].key, "detergentId")
        XCTAssertEqual(features[0].name, "洗衣液")
        XCTAssertEqual(features[0].options.map(\.id), [11, 12])
        XCTAssertEqual(features[0].options[1].priceText, "1.00 元")
        XCTAssertEqual(features[0].defaultPaidOption?.id, 12, "勾选后默认落到付费项，而不是「不加」")
    }

    func testSkipsFeatureWithoutOptionsOrKey() {
        let json: [String: Any] = [
            "additionDevices": [
                "washingPartnerFeature": [
                    ["name": "没有 key"],
                    ["key": "emptyOptions", "options": []],
                ],
            ],
        ]
        XCTAssertTrue(WasherAddons.features(from: json).isEmpty)
    }

    /// 加购项以 feature.key 为字段名并入请求体
    func testMergeAddonsIntoPayload() {
        let base = WasherOrder.createPayload(
            device: WasherOrder.Device(deviceID: "d", deviceTypeID: 1, storeID: "s",
                                       orderEnabled: true, reason: ""),
            program: WasherOrder.Program(id: 101, name: "标准洗", priceFen: 300, minutes: 40)
        )
        let merged = WasherAddons.merge(into: base, selections: ["detergentId": 12])
        XCTAssertEqual(merged["detergentId"] as? Int, 12)
        XCTAssertEqual(merged["type"] as? Int, 1, "原有字段不能丢")
    }

    func testAddonTotal() {
        let features = WasherAddons.features(from: programWithAddons)
        let total = WasherAddons.totalFen(features, selections: ["detergentId": 12, "disinfectantId": 21])
        XCTAssertEqual(total, 250)
    }

    func testAddonTotalIgnoresUnknownSelection() {
        let features = WasherAddons.features(from: programWithAddons)
        XCTAssertEqual(WasherAddons.totalFen(features, selections: ["nope": 99]), 0)
    }

    // MARK: - 门店 id 兜底

    func testStoreIDFromProgramsResponse() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "store": ["id": "store-7"],
        ])
        XCTAssertEqual(WasherOrder.storeID(result), "store-7")
    }

    func testStoreIDMissingReturnsEmpty() {
        XCTAssertEqual(
            WasherOrder.storeID(UJingAPI.UJingResult(code: 0, message: "", data: [:])),
            ""
        )
    }

    // MARK: - 勾选式加购（默认不勾）

    /// 默认不勾：请求体里不能出现任何加购字段
    func testNoAddonKeysWhenNothingSelected() {
        var device = WasherOrder.Device()
        device.deviceID = "d"
        device.deviceTypeID = 1
        device.storeID = "s"
        let base = WasherOrder.createPayload(
            device: device,
            program: WasherOrder.Program(id: 101, name: "标准洗", priceFen: 300, minutes: 40)
        )
        let merged = WasherAddons.merge(into: base, selections: [:])
        XCTAssertEqual(merged.count, base.count)
        XCTAssertNil(merged["detergentId"])
    }

    /// 只勾一个：只出现那一个 key
    func testOnlyCheckedFeatureIsSent() {
        var device = WasherOrder.Device()
        device.deviceID = "d"
        device.deviceTypeID = 1
        device.storeID = "s"
        let base = WasherOrder.createPayload(
            device: device,
            program: WasherOrder.Program(id: 101, name: "标准洗", priceFen: 300, minutes: 40)
        )
        let merged = WasherAddons.merge(into: base, selections: ["detergentId": 12])
        XCTAssertEqual(merged["detergentId"] as? Int, 12)
        XCTAssertNil(merged["disinfectantId"], "没勾的不该出现")
    }

    /// 「不加（0 元）」这类选项不会被当成默认付费项
    func testPaidOptionSkipsFreeOption() {
        let features = WasherAddons.features(from: programWithAddons)
        XCTAssertEqual(features[0].paidOptions.map(\.id), [12])
        XCTAssertEqual(features[0].defaultPaidOption?.priceFen, 100)
    }

    func testTotalOnlyCountsChecked() {
        let features = WasherAddons.features(from: programWithAddons)
        XCTAssertEqual(WasherAddons.totalFen(features, selections: [:]), 0)
        XCTAssertEqual(WasherAddons.totalFen(features, selections: ["detergentId": 12]), 100)
        XCTAssertEqual(
            WasherAddons.totalFen(features, selections: ["detergentId": 12, "disinfectantId": 21]),
            250
        )
    }

    // MARK: - 支付参数解析（白屏排查）

    /// 真实结构：data.payInfo.orderInfo
    func testPayInfoNestedOrderInfo() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "payInfo": ["orderInfo": "app_id=1&sign=x"],
        ])
        guard case .needsAlipay(let info, let url) = WasherOrder.payOutcome(result) else {
            return XCTFail("应判为需要支付宝")
        }
        XCTAssertEqual(info, "app_id=1&sign=x")
        XCTAssertTrue(url.isEmpty)
    }

    /// 少数版本 payInfo 是 JSON 字符串
    func testPayInfoAsJSONString() {
        let nested = #"{"orderInfo":"app_id=2"}"#
        let result = UJingAPI.UJingResult(code: 0, message: "", data: ["payInfo": nested])
        guard case .needsAlipay(let info, _) = WasherOrder.payOutcome(result) else {
            return XCTFail("payInfo 为字符串时应能解析")
        }
        XCTAssertEqual(info, "app_id=2")
    }

    /// 服务端直接给 alipays:// 链接
    func testDirectURLFromServer() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "url": "alipays://pay/1",
        ])
        guard case .needsAlipay(_, let url) = WasherOrder.payOutcome(result) else {
            return XCTFail()
        }
        XCTAssertEqual(url, "alipays://pay/1")
    }

    func testDescribeProducesJSON() {
        let result = UJingAPI.UJingResult(code: 0, message: "ok", data: ["orderId": "1"])
        XCTAssertTrue(WasherOrder.describe(result).contains("orderId"))
    }

    // MARK: - 支付渠道

    func testParsesChannelList() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            "list": [
                ["channel": "alipay", "name": "支付宝"],
                ["channel": "alipayF2F", "name": "支付宝当面付"],
            ],
        ])
        let channels = WasherOrder.payChannels(result)
        XCTAssertEqual(channels.map(\.channel), ["alipay", "alipayF2F"])
        XCTAssertEqual(channels[1].name, "支付宝当面付")
    }

    /// 字段名不同也能解析（code/payChannel/type + title）
    func testParsesAlternativeChannelFields() {
        let result = UJingAPI.UJingResult(code: 0, message: "", data: [
            ["code": "alipay", "title": "支付宝"],
            ["payChannel": "unionPay", "channelName": "银联"],
            ["type": "wechatPay"],
        ])
        let channels = WasherOrder.payChannels(result)
        XCTAssertEqual(channels.map(\.channel), ["alipay", "unionPay", "wechatPay"])
        XCTAssertEqual(channels[2].name, "wechatPay", "没有名称时用渠道名")
    }

    /// 解析不出来时返回空，不补造可用渠道
    func testEmptyWhenUnrecognised() {
        XCTAssertTrue(WasherOrder.payChannels(
            UJingAPI.UJingResult(code: 0, message: "", data: ["foo": 1])
        ).isEmpty)
        XCTAssertTrue(WasherOrder.payChannels(
            UJingAPI.UJingResult(code: 500, message: "err", data: nil)
        ).isEmpty)
    }

    func testAlipayChannelsKeepServerBranchAndExcludeWechat() {
        // 合成响应：覆盖上游代码使用的 channels 形状，不冒充真实抓包。
        let result = UJingAPI.UJingResult(code: 0, message: "", data: ["channels": [
            ["channel": "wechatPay", "name": "微信", "branchType": 1],
            ["channel": "alipay", "name": "支付宝", "branchType": 2],
            ["channel": "alipayF2F", "name": "支付宝当面付", "branchType": 7],
            ["channel": "alipayF2F", "needUpgrade": true, "branchType": 9]
        ]])
        let channels = WasherOrder.alipayChannels(WasherOrder.payChannels(result))
        XCTAssertEqual(channels.map(\.channel), ["alipayF2F", "alipay"])
        XCTAssertEqual(channels.map(\.branchType), [7, 2])
        XCTAssertTrue(WasherOrder.alipayChannels([.init(channel: "wechatPay", name: "微信")]).isEmpty)
    }

}
