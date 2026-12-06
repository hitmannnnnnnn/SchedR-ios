import XCTest
@testable import SchedR

/// 电费接口的解析与密码映射。
///
/// 键盘映射的测试数据来自**真实服务器响应**（Tests/Fixtures/power_keyboard_slim.json，
/// 由 `http://wxykt.tiangong.edu.cn/berserker-secure/keyboard` 实际抓取），
/// 不是编造的——这条数据里映射出来的字符含反引号、引号、反斜杠和字母，
/// 靠猜是写不出来的。
final class PowerAPITests: XCTestCase {

    private func fixtureData(_ name: String) throws -> Data {
        let bundle = Bundle(for: PowerAPITests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: name, withExtension: "json"),
            "测试资源缺失：\(name).json（检查 project.yml 是否把 Tests/Fixtures 加进 resources）"
        )
        return try Data(contentsOf: url)
    }

    // MARK: - 密码映射

    func testMapPasswordUsesRealKeyTable() {
        // 真实键表下标：0=E 1=C 2=` 3=" 4=? 5=T 6=m 7=B 8=\ 9=r
        let keys = "EC`\"?TmB\\r"

        XCTAssertEqual(PowerAPI.mapPassword("1234", keys: keys), "C`\"?")
        XCTAssertEqual(PowerAPI.mapPassword("1800", keys: keys), "C\\EE")
        XCTAssertEqual(PowerAPI.mapPassword("0000", keys: keys), "EEEE")
        XCTAssertEqual(PowerAPI.mapPassword("9999", keys: keys), "rrrr")
    }

    func testMapPasswordKeepsNonDigits() {
        let keys = "EC`\"?TmB\\r"
        XCTAssertEqual(PowerAPI.mapPassword("abc123", keys: keys), "abcC`\"")
        XCTAssertEqual(PowerAPI.mapPassword("A!1", keys: keys), "A!C")
    }

    func testMapPasswordHandlesShortKeyTable() {
        // 键表异常时不能崩：越界的数字保持原样
        XCTAssertEqual(PowerAPI.mapPassword("19", keys: "12"), "29")
        XCTAssertEqual(PowerAPI.mapPassword("1", keys: ""), "1")
    }

    // MARK: - 键盘解析

    func testParseKeyboardFromLiveFixture() throws {
        let data = try fixtureData("power_keyboard_slim")
        let parsed = try PowerAPI.parseKeyboard(data)

        XCTAssertEqual(parsed.keys, "EC`\"?TmB\\r", "键位表长度必须是 10")
        XCTAssertEqual(parsed.keys.count, 10)
        XCTAssertEqual(parsed.uuid, "aaa5180b-f116-4244-a569-379e35cbc73e")
    }

    func testParseKeyboardRejectsMissingData() {
        XCTAssertThrowsError(try PowerAPI.parseKeyboard(Data("{}".utf8)))
        XCTAssertThrowsError(try PowerAPI.parseKeyboard(Data("not json".utf8)))
        // 键表不足 10 位
        let short = Data(#"{"data":{"numberKeyboard":"123","uuid":"x"}}"#.utf8)
        XCTAssertThrowsError(try PowerAPI.parseKeyboard(short))
    }

    // MARK: - 四层选择

    // 说明：Nodes / Meter 两类响应里，**结构**来自 Kotlin 的解析代码（字段名 name/value、
    // map.showData/data），但下面的内联 JSON 是合成的，只用于验证分支走向；
    // 真正的抓包样本只有 power_keyboard_slim.json 和 power_unauthorized.json 两个。

    func testParseNodes() throws {
        let json = """
        {"code":200,"map":{"data":[
          {"name":"示例苑公寓10号楼","value":"7710"},
          {"name":"无值节点","value":""},
          {"name":"5层","value":"7771"}
        ]}}
        """
        let nodes = try PowerAPI.parseNodes(Data(json.utf8))
        XCTAssertEqual(nodes.count, 2, "没有 value 的节点应被丢弃")
        XCTAssertEqual(nodes[0].name, "示例苑公寓10号楼")
        XCTAssertEqual(nodes[0].value, "7710")
    }

    func testParseNodesEmptyWhenNoMap() throws {
        let nodes = try PowerAPI.parseNodes(Data(#"{"code":200}"#.utf8))
        XCTAssertTrue(nodes.isEmpty)
    }

    // MARK: - 读表

    func testParseMeterSuccess() throws {
        let json = """
        {"code":200,"map":{
          "showData":{"剩余电量":"137.78","设备名称":"501宿舍"},
          "data":{"deviceCode":"E-7772-006445","roomId":"7772"}
        }}
        """
        let meter = try PowerAPI.parseMeter(Data(json.utf8), fallbackRoom: "fallback")
        XCTAssertEqual(meter.battery, "137.78")
        XCTAssertEqual(meter.deviceName, "501宿舍")
        XCTAssertEqual(meter.deviceCode, "E-7772-006445")
        XCTAssertEqual(meter.roomID, "7772")
    }

    func testParseMeterFallsBackWhenFieldsMissing() throws {
        let json = #"{"code":200,"map":{"showData":{},"data":{}}}"#
        let meter = try PowerAPI.parseMeter(Data(json.utf8), fallbackRoom: "7772")
        XCTAssertEqual(meter.battery, "—", "缺字段时用占位符而不是空串")
        XCTAssertEqual(meter.roomID, "7772")
    }

    func testParseMeterDetectsExpiredToken() throws {
        // 真实响应（见 Fixtures/power_unauthorized.json，实测 HTTP 401）：
        // {"code":401,"message":"请求未授权"} —— 注意字段是 message 不是 msg
        let data = try fixtureData("power_unauthorized")
        XCTAssertThrowsError(try PowerAPI.parseMeter(data, fallbackRoom: "1")) { error in
            guard case let PowerAPI.PowerError.authExpired(message) = error else {
                return XCTFail("401 应映射成 authExpired，实际：\(error)")
            }
            XCTAssertEqual(message, "请求未授权")
        }
    }

    func testParseMeterReportsBusinessError() {
        // 合成响应：只验证「非 200 且非 401」的分支走向，
        // 字段名取自真实响应（message），不声称这是某次真实抓包。
        let json = #"{"code":500,"message":"服务异常"}"#
        XCTAssertThrowsError(try PowerAPI.parseMeter(Data(json.utf8), fallbackRoom: "1")) { error in
            XCTAssertEqual((error as? PowerAPI.PowerError)?.errorDescription, "服务异常")
        }
    }

    // MARK: - 解析边界

    /// 服务端把 code 给成字符串时要能识别，否则会误报「查询失败（0）」
    func testStringStatusCodeIsAccepted() throws {
        let json = """
        {"code":"200","map":{"showData":{"剩余电量":"88.5"},"data":{"roomId":"r9"}}}
        """
        let meter = try PowerAPI.parseMeter(Data(json.utf8), fallbackRoom: "fb")
        XCTAssertEqual(meter.battery, "88.5")
        XCTAssertEqual(meter.roomID, "r9")
    }

    /// 字符串形式的 401 也要识别成「登录过期」，而不是普通业务错误
    func testStringStatus401MeansExpired() {
        let json = """
        {"code":"401","message":"token expired"}
        """
        XCTAssertThrowsError(try PowerAPI.parseMeter(Data(json.utf8), fallbackRoom: "fb")) { error in
            guard let powerError = error as? PowerAPI.PowerError,
                  case .authExpired(let message) = powerError else {
                return XCTFail("应判为 authExpired，实际：\(error)")
            }
            XCTAssertEqual(message, "token expired")
        }
    }

    /// 键盘 keys 正好 10 位是下限，不能因为「刚好等于」被拒
    func testKeyboardAcceptsExactlyTenKeys() throws {
        let json = """
        {"code":200,"data":{"numberKeyboard":"0123456789","uuid":"u-1"}}
        """
        let result = try PowerAPI.parseKeyboard(Data(json.utf8))
        XCTAssertEqual(result.keys.count, 10)
        XCTAssertEqual(result.uuid, "u-1")
    }

    /// 完全不是 JSON → 明确报 badPayload，而不是空结果
    func testKeyboardRejectsNonJSON() {
        XCTAssertThrowsError(try PowerAPI.parseKeyboard(Data("not json".utf8)))
    }

    /// 缺 data 字段 → 报 badPayload
    func testKeyboardRejectsMissingData() {
        XCTAssertThrowsError(try PowerAPI.parseKeyboard(Data(#"{"code":200}"#.utf8)))
    }

    /// 节点里 value 是数字而不是字符串 → 视为无值，跳过
    func testNodeWithNumericValueIsSkipped() throws {
        let json = """
        {"map":{"data":[{"name":"5层","value":7771},{"name":"6层","value":"7772"}]}}
        """
        let nodes = try PowerAPI.parseNodes(Data(json.utf8))
        XCTAssertEqual(nodes.count, 1, "数字型 value 不当作可用节点")
        XCTAssertEqual(nodes[0].value, "7772")
    }

    /// 节点缺 name 但有 value → 保留，名字为空（界面会显示成未知）
    func testNodeWithoutNameKept() throws {
        let json = """
        {"map":{"data":[{"value":"1001"}]}}
        """
        let nodes = try PowerAPI.parseNodes(Data(json.utf8))
        XCTAssertEqual(nodes.count, 1, "有 value 就能继续往下点")
        XCTAssertEqual(nodes[0].name, "")
    }

    /// 读表成功但 map 缺失 → badPayload
    func testMeterMissingMap() {
        XCTAssertThrowsError(try PowerAPI.parseMeter(Data(#"{"code":200}"#.utf8),
                                                     fallbackRoom: "fb")) { error in
            guard let powerError = error as? PowerAPI.PowerError,
                  case .badPayload = powerError else {
                return XCTFail("应报 badPayload，实际：\(error)")
            }
        }
    }

    /// intValue 同时接受数字与字符串
    func testIntValueAcceptsBoth() {
        XCTAssertEqual(PowerAPI.intValue(200), 200)
        XCTAssertEqual(PowerAPI.intValue("200"), 200)
        XCTAssertEqual(PowerAPI.intValue(" 401 "), 401)
        XCTAssertNil(PowerAPI.intValue("abc"))
        XCTAssertNil(PowerAPI.intValue(nil))
    }

    // MARK: - 服务端错误信息（真实抓包）

    /// 实测：登录用错密码时服务端返回的不是 401，而是
    /// HTTP 400 {"status":400,"message":"用户名或密码错误","code":8000}
    /// 如果只显示「HTTP 400」，用户会以为接口坏了。
    func testServerMessageExtractsPasswordError() throws {
        let json = """
        {"status":400,"message":"用户名或密码错误","code":8000,"data":null}
        """
        XCTAssertEqual(
            PowerAPI.serverMessage(in: Data(json.utf8)),
            "用户名或密码错误"
        )
    }

    func testServerMessageFallsBackToMsg() {
        XCTAssertEqual(
            PowerAPI.serverMessage(in: Data(#"{"msg":"  token expired  "}"#.utf8)),
            "token expired",
            "msg 字段同样可用，且要裁掉首尾空白"
        )
    }

    func testServerMessageIsNilWhenNoText() {
        XCTAssertNil(PowerAPI.serverMessage(in: Data(#"{"code":8000}"#.utf8)))
        XCTAssertNil(PowerAPI.serverMessage(in: Data("not json".utf8)))
        XCTAssertNil(PowerAPI.serverMessage(in: Data(#"{"message":"   "}"#.utf8)))
    }
}
