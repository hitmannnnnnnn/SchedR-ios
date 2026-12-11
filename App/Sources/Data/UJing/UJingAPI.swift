import Foundation

/// U净（洗衣 / 饮水 / 洗浴 / 吹风）的接口层。
///
/// ⚠️ **未在真机验证**：登录需要短信验证码，我无法代替用户接收短信，
/// 所以成功态的响应没有真实样本。这里移植的是**请求构造与响应解析**，
/// 逐条对应上游 `UJingApi.kt`（含那些踩过的坑）。
///
/// 只实现「只读 + 登录」：下单、激活用水码这类会花钱的操作**故意不做** ——
/// 在无法验证的情况下让用户花钱，风险不可接受。
enum UJingAPI {

    static let base = URL(string: "https://phoenix.ujing.online/api/v1/")!

    static let codeLogin = "ZA"
    static let codeWasher = "BA"
    static let codeWater = "CA"
    static let codeShower = "DA"
    static let codeDryer = "FA"

    static let appVersion = "2.4.14"
    static let weexVersion = "1.1.68"
    static let mobileBrand = "HUAWEI"
    static let mobileModel = "HBN-AL00"
    static let userAgent = "okhttp/4.3.1"

    /// 默认服务主体（天津工业大学）
    static let defaultSubjectID = 38057

    // MARK: - 结果封装

    struct UJingResult {
        var code: Int
        var message: String
        var data: Any?

        var ok: Bool { code == 0 }
        var object: [String: Any]? { data as? [String: Any] }
        var array: [Any]? { data as? [Any] }

        /// 设备控制类接口的受理判定：`code == 0`，或 `code == 1703` 且 `data.errorCode == 0`
        var accepted: Bool {
            if code == 0 { return true }
            guard code == 1703, let object else { return false }
            let errorCode = (object["errorCode"] as? NSNumber)?.intValue ?? -1
            return errorCode == 0
        }
    }

    enum UJingError: LocalizedError, Equatable {
        case emptyResponse(Int)
        case badFormat(Int)
        case http(Int)
        case message(String, code: Int)

        var errorDescription: String? {
            switch self {
            case .emptyResponse(let status): return "服务返回为空（HTTP \(status)）"
            case .badFormat(let status): return "服务返回格式异常（HTTP \(status)）"
            case .http(let status): return "请求失败（HTTP \(status)）"
            case .message(let text, let code): return text.isEmpty ? "请求失败（code \(code)）" : text
            }
        }
    }

    // MARK: - 纯逻辑（可单测）

    /// 请求头。H5 通道与 Weex 通道完全不同 —— 这是上游踩过坑的地方。
    static func headers(appCode: String, token: String, h5: Bool) -> [String: String] {
        var headers: [String: String] = [
            "x-app-code": appCode,
            "x-app-version": appVersion,
        ]

        if h5 {
            headers["Content-Type"] = "application/json; charset=utf-8"
        } else {
            headers["x-mobile-brand"] = mobileBrand
            headers["x-mobile-model"] = mobileModel
            headers["x-mobile-id"] = ""
            headers["weex-version"] = weexVersion
            headers["accept-encoding"] = "identity"
            headers["User-Agent"] = userAgent
        }

        if !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }
        return headers
    }

    /// 完整 URL。H5 通道要在路径前插入业务码 `CA/`。
    static func url(path: String, h5: Bool) -> URL? {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let full = h5 ? "CA/" + trimmed : trimmed
        return URL(string: base.absoluteString + full)
    }

    /// 解析响应体。
    ///
    /// 上游明确处理了两种「成功但没有正常 JSON」的情况：
    ///  · 2xx + 空 body（例如 `orders/cancelOrder`）→ 视为成功；
    ///  · 2xx + 非 JSON（纯文本/HTML 片段）→ 视为成功，取前 200 字作为 message。
    static func parseResponse(status: Int, body: String) throws -> UJingResult {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if (200...299).contains(status) { return UJingResult(code: 0, message: "", data: nil) }
            throw UJingError.emptyResponse(status)
        }

        guard let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            if (200...299).contains(status) {
                return UJingResult(
                    code: 0, message: String(trimmed.prefix(200)), data: nil
                )
            }
            throw UJingError.badFormat(status)
        }

        let code = (object["code"] as? NSNumber)?.intValue ?? -1
        let message = (object["message"] as? String) ?? ""

        // ★ JSONSerialization 把 JSON 的 null 解析成 NSNull，不是 nil。
        //   短信验证码接口真实返回 {"data":null}，不归一会让 `data == nil` 判断失效。
        //   变量名用 payload：上面的 guard 已经绑定了 data（UTF-8 字节），不能重名。
        let rawData = object["data"]
        let payload: Any? = (rawData is NSNull) ? nil : rawData

        return UJingResult(code: code, message: message, data: payload)
    }

    // MARK: - 底层请求

    static func call(
        method: String,
        path: String,
        appCode: String,
        token: String = "",
        body: [String: Any]? = nil,
        h5: Bool = false
    ) async throws -> UJingResult {
        guard let url = url(path: path, h5: h5) else {
            throw UJingError.message("URL 拼接失败", code: -1)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        for (key, value) in headers(appCode: appCode, token: token, h5: h5) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if method == "POST" {
            let payload = body ?? [:]
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            }
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        return try parseResponse(status: status, body: text)
    }

    // MARK: - 登录（只读）

    /// 发送短信验证码。
    ///
    /// ★ 真实路径是 `v1/captcha`（拼接后是 `/api/v1/v1/captcha`，双 v1）。
    /// `AFS_SWITCH_OFF` 是跳过阿里云一键登录风控的占位符。
    static func sendCaptcha(mobile: String, voice: Bool = false) async throws -> UJingResult {
        let type = voice ? 3 : 1
        let path = "v1/captcha?mobile=\(mobile)&type=\(type)"
            + "&sessionId=AFS_SWITCH_OFF&token=AFS_SWITCH_OFF&sig=AFS_SWITCH_OFF"
        return try await call(method: "GET", path: path, appCode: codeLogin)
    }

    /// 登录。成功时 data 含 token / nickName / mobile / serviceSubjectId / college。
    static func login(mobile: String, captcha: String) async throws -> UJingResult {
        try await call(
            method: "POST", path: "login", appCode: codeLogin,
            body: ["mobile": mobile, "captcha": captcha]
        )
    }

    // MARK: - 饮水（只读）

    /// 取水码查询（只读，不改状态）
    static func waterFixCode(token: String, subjectID: Int) async throws -> UJingResult {
        // ★ 这条**不能**加 CA/ 前缀：实测
        //   GET  /api/v1/water/fixCode?...              → 401（路由存在）
        //   GET  /api/v1/CA/water/fixCode?...           → 404 page not found
        //   上游这里写的是 h5 = true（即会加 CA/），本身就 404 —— 所以照抄会一直错。
        try await call(
            method: "GET", path: "water/fixCode?serviceSubjectId=\(subjectID)",
            appCode: codeWater, token: token, h5: false
        )
    }

    /// 饮水订单列表。★ 参数是 page/limit（pageNum/pageSize 会报 2040301）。
    static func waterOrderList(
        token: String, page: Int = 1, limit: Int = 20
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "water/waterOrderList", appCode: codeWater,
            token: token, body: ["page": page, "limit": limit], h5: true
        )
    }

    // MARK: - 洗浴（只读）

    /// 门店列表
    // MARK: - 吹风机（付费：扫码下单；启动需蓝牙，见 DryerOrder 注释）

    /// 扫吹风机二维码。★ 二维码是 URL，必须整条传（只传 cd 会报 1002）。
    static func dryerScan(token: String, qrCode: String) async throws -> UJingResult {
        try await call(
            method: "POST", path: "controlBox/devices/scan",
            appCode: codeDryer, token: token,
            body: ["qrCode": qrCode], h5: false
        )
    }

    /// 机柜下的子设备（左右两台）
    static func dryerDevices(token: String, hubID: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "controlBox/devices/\(hubID)/info",
            appCode: codeDryer, token: token, h5: false
        )
    }

    /// 子设备状态：status 1=空闲 3=使用中
    static func dryerStatus(token: String, subDeviceID: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "controlBox/devices/\(subDeviceID)/status",
            appCode: codeDryer, token: token, h5: false
        )
    }

    /// 档位与门店：`data.{device, store, workModelId, workModels[]}`
    static func dryerModels(token: String, subDeviceID: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "controlBox/devices/\(subDeviceID)/model",
            appCode: codeDryer, token: token, h5: false
        )
    }

    /// 下单。官方 placeOrder.js 的请求体：hubDeviceId / subDeviceId /
    /// hubDeviceModelId(=1) / hubPriceTagId。
    static func dryerCreateOrder(
        token: String, hubDeviceID: String, subDeviceID: String, priceTagID: Int
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "controlBox/orders/create",
            appCode: codeDryer, token: token,
            body: [
                "hubDeviceId": hubDeviceID,
                "subDeviceId": subDeviceID,
                "hubDeviceModelId": 1,
                "hubPriceTagId": priceTagID,
            ],
            h5: false
        )
    }

    /// 支付参数（上游默认 channel=alipay）
    static func dryerPayArguments(
        token: String, orderID: String, channel: String = "alipay", branchType: Int = 0
    ) async throws -> UJingResult {
        let path = "payment/arguments?channel=\(channel)&orderId=\(orderID)&couponId="
            + "&isUseRedPacket=false&redPacketId=0&alipayF2FNoAds=false"
            + "&branchType=\(branchType)&jumpToAliMini=false&payVersion=1"
        return try await call(
            method: "GET", path: path, appCode: codeDryer, token: token, h5: false
        )
    }

    /// 运行中的吹风机订单
    static func dryerRunningOrders(token: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "controlBox/orders/running",
            appCode: codeDryer, token: token, h5: false
        )
    }

    /// 吹风机蓝牙协议：先连接和上报，再同步状态、获取服务端签发的启动帧。
    static func dryerBluetooth(token: String, action: String, body: [String: Any]) async throws -> UJingResult {
        guard ["dataReport", "commandInfoByType", "startWash"].contains(action) else {
            throw UJingError.message("未知吹风机动作", code: -1)
        }
        return try await call(method: "POST", path: "controlBox/devices/" + action,
                              appCode: codeDryer, token: token, body: body)
    }

    // MARK: - 洗衣（付费：扫码下单 + 小票支付）

    /// 扫洗衣机二维码。`data.result` 含 deviceId / deviceTypeId /
    /// createOrderEnabled / reason。
    static func washerScan(token: String, qrCode: String) async throws -> UJingResult {
        try await call(
            method: "POST", path: "devices/scanWasherCode",
            appCode: codeWasher, token: token,
            body: ["qrCode": qrCode], h5: false
        )
    }

    /// 该设备的洗衣套餐：`data.deviceWashModel[]`
    static func washerPrograms(token: String, deviceID: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "app/washer/devices/program/info?deviceId=\(deviceID)",
            appCode: codeWasher, token: token, h5: false
        )
    }

    /// 下单。字段名与上游一致：type 1=洗衣机 2=烘干机。
    static func washerCreateOrder(
        token: String, body: [String: Any]
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "orders/create",
            appCode: codeWasher, token: token, body: body, h5: false
        )
    }

    /// 取支付参数。channel = "ticketPay"（小票余额）或 "alipay"。
    static func washerPayArguments(
        token: String, orderID: String, channel: String, branchType: Int = 0
    ) async throws -> UJingResult {
        let path = "payment/arguments?channel=\(channel)&orderId=\(orderID)"
            + "&payVersion=1&couponId=&isUseRedPacket=false&redPacketId=0"
            + "&alipayF2FNoAds=false&branchType=\(branchType)&jumpToAliMini=false"
        return try await call(
            method: "GET", path: path, appCode: codeWasher, token: token, h5: false
        )
    }

    /// 这一单可用的支付渠道。
    ///
    /// 官方收银台是「按这一单」拉渠道的（带上 orderId / serviceSubjectId / deviceId）。
    /// 不同账户可用渠道不同，所以先问服务端，而不是写死 alipay。
    static func payMethods(
        token: String, orderID: String, subjectID: Int, deviceID: String = ""
    ) async throws -> UJingResult {
        var path = "payment/methods?orderId=\(orderID)&serviceSubjectId=\(subjectID)"
        if !deviceID.isEmpty { path += "&deviceId=\(deviceID)" }
        return try await call(
            method: "GET", path: path, appCode: codeWasher, token: token, h5: false
        )
    }

    /// 店铺小票充值档位。`data.list[].{id, price(分), giftAmount(分)}`
    static func rechargeItems(token: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "app/bill/recharge/itemV2",
            appCode: codeWasher, token: token, h5: false
        )
    }

    /// 创建充值单。
    ///
    /// 真实请求体来自 `water/buyticket.js` 的 goPay()：
    /// `{serviceSubjectId, totalFee, channel, redPacketId, branchType, payVersion}`。
    /// ★ 字段是 `channel` / `totalFee`（分），不是 payChannel / itemId。
    static func rechargeCreate(
        token: String, totalFeeFen: Int, channel: String, subjectID: Int
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "bill/recharge/create",
            appCode: codeWasher, token: token,
            body: [
                "serviceSubjectId": subjectID,
                "totalFee": totalFeeFen,
                "channel": channel,
                "redPacketId": 0,
                "branchType": 0,
                "payVersion": 1,
            ],
            h5: false
        )
    }

    /// 最近一笔充值单的支付状态。`data.status == 2` 表示已支付。
    static func rechargeLastStatus(token: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "bill/rechargeOrder/lastStatus",
            appCode: codeWasher, token: token, h5: false
        )
    }

    /// 轮询支付结果：`data.status == "3"` 表示成功。
    static func lastPayStatus(token: String, orderID: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "app/payment/\(orderID)/lastPayStatus",
            appCode: codeWasher, token: token, h5: false
        )
    }

    /// 进行中订单
    static func washerRunning(token: String) async throws -> UJingResult {
        try await call(
            method: "GET", path: "orders/running",
            appCode: codeWasher, token: token, h5: false
        )
    }

    // MARK: - 洗浴（付费：激活用水码）

    /// 设置 / 更新用水码。★ 只传 6 位，服务端返回补齐的 8 位。
    static func showerCodeSet(
        token: String, subjectID: Int, code6: String, update: Bool
    ) async throws -> UJingResult {
        try await call(
            method: "POST",
            path: update ? "shower/showerCode/update" : "shower/showerCode/create",
            appCode: codeShower, token: token,
            body: ["serviceSubjectId": subjectID, "code": String(code6.prefix(6))],
            h5: false
        )
    }

    /// 查询用水码（8 位）
    static func showerCodeGet(token: String, subjectID: Int) async throws -> UJingResult {
        try await call(
            method: "GET", path: "shower/showerCode?serviceSubjectId=\(subjectID)",
            appCode: codeShower, token: token, h5: false
        )
    }

    /// 激活用水码。
    /// ★ `activateTime` 单位是**秒**；不能传 hours 字段（会报 2030301）。
    static func showerActivate(
        token: String, subjectID: Int, storeID: String, code8: String, hours: Int
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "shower/showerCode/activate",
            appCode: codeShower, token: token,
            body: ShowerAction.activatePayload(
                subjectID: subjectID, storeID: storeID, code8: code8, hours: hours
            ),
            h5: false
        )
    }

    /// 取消激活。★ 必须带 storeId，否则 2030301。
    static func showerCancel(
        token: String, subjectID: Int, storeID: String, code8: String
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "shower/showerCode/cancel",
            appCode: codeShower, token: token,
            body: ShowerAction.cancelPayload(
                subjectID: subjectID, storeID: storeID, code8: code8
            ),
            h5: false
        )
    }

    // MARK: - 饮水（付费：下单取水）

    /// 切服务主体 / 校验设备（扫码后第一步）。
    ///
    /// 上游：`water/changeWithScan`，body 里的 `moduleId` 固定 "7"（饮水机档位）。
    /// 返回的 `data` 里有 `newServiceSubjectId`、`balance`（分）、
    /// `waterForceSmartCard`（=1 表示一卡通模式，机器上刷卡才出水）。
    static func waterChangeSubject(
        token: String, deviceCode: String, moduleID: String = "7"
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "water/serviceSubject/changeWithScan",
            appCode: codeWater, token: token,
            body: ["cd": deviceCode, "moduleId": moduleID],
            h5: true
        )
    }

    /// 下单取水。成功后 `data.orderId` 用于轮询。
    static func waterCreateOrder(
        token: String, deviceCode: String, moduleID: String = "7",
        subjectID: String, productNum: Int = 1
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "water/createWaterOrder",
            appCode: codeWater, token: token,
            body: [
                "deviceId": deviceCode,
                "moduleId": moduleID,
                "serviceSubjectId": subjectID,
                "productNum": productNum,
            ],
            h5: true
        )
    }

    /// 订单详情（轮询用）。orderStatus：50 完成 / 51 超时 / 53 取消。
    static func waterOrderDetail(
        token: String, orderID: String
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "water/waterOrderDetail",
            appCode: codeWater, token: token,
            body: ["orderId": orderID, "orderType": 0],
            h5: true
        )
    }

    /// 设置取水码（4 位/任意长度关键词，上游叫 keyword）。
    static func waterFixCodeSet(
        token: String, subjectID: Int, keyword: String
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "water/fixCode",
            appCode: codeWater, token: token,
            body: ["serviceSubjectId": subjectID, "keyword": keyword],
            h5: false   // 同 waterFixCode：不走 CA/ 通道
        )
    }

    /// 启停取水码。`disable` 1 = 停用，0 = 启用。
    static func waterFixCodeStatus(
        token: String, subjectID: Int, disable: Bool
    ) async throws -> UJingResult {
        try await call(
            method: "POST", path: "water/fixCodeStatus",
            appCode: codeWater, token: token,
            body: ["serviceSubjectId": subjectID, "disable": disable ? 1 : 0],
            h5: false   // 同 waterFixCode
        )
    }

    static func showerStores(token: String, subjectID: Int) async throws -> UJingResult {
        try await call(
            method: "GET",
            path: "shower/serviceSubject/store?serviceSubjectId=\(subjectID)",
            appCode: codeShower, token: token
        )
    }

    /// 用户洗浴状态；status 0/3 表示未激活，ttl 为剩余秒数
    static func showerUserStatus(token: String, subjectID: Int) async throws -> UJingResult {
        try await call(
            method: "GET", path: "shower/user/status?serviceSubjectId=\(subjectID)",
            appCode: codeShower, token: token
        )
    }

    // MARK: - 余额与洗衣（⚠️ 未验证：需要重新登录才能试）

    /// 账户余额。
    ///
    /// 上游明确写了两个坑：
    ///  · query 名是 `serviceSubjectId`，不是 `subjectId`，漏了直接返回 1002；
    ///  · 返回 `data.{rechargeBalance, giftBalance, channelBalance}`，单位是**分**。
    ///
    /// ⚠️ 未用真实响应验证（需要重新登录，会再发一条短信）。
    static func balance(
        token: String, subjectID: Int = defaultSubjectID
    ) async throws -> UJingResult {
        try await call(
            method: "GET", path: "bill/user/balance?serviceSubjectId=\(subjectID)",
            appCode: codeWasher, token: token
        )
    }

    /// 洗衣机 / 烘干机订单历史（BA 通道）。
    ///
    /// 上游注释提到实测某账号 `data` 恒为 `[]` 但 `code` 为 0 ——
    /// 所以空数组是正常状态，不能当错误。
    ///
    /// ⚠️ 未验证，且**没有真实样本可以推断订单字段**，因此只返回原始结果，
    /// 不编造模型结构。
    static func washerHistory(token: String) async throws -> UJingResult {
        try await call(method: "GET", path: "orders/history", appCode: codeWasher, token: token)
    }

}
