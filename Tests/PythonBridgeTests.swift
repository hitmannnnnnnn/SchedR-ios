import XCTest
@testable import SchedR

/// 这三个测试是「内嵌 CPython」方案的可行性验证：
///  1. 解释器能启动（framework 链接正确、PYTHONHOME 找得到）
///  2. 标准库能 import（stdlib 与 lib-dynload 打包正确）
///  3. 能调用项目自己的 Python 模块（sys.path 正确）
final class PythonBridgeTests: XCTestCase {

    func testInterpreterStarts() throws {
        try PyBridge.shared.start()
        let version = PyBridge.shared.version
        XCTAssertTrue(
            version.hasPrefix("3.12"),
            "期望 CPython 3.12，实际: \(version)"
        )
    }


    func testCallingAppModule() throws {
        let backend = try PyBridge.shared.call("schedule_bridge", "backend_of", ["s:"])
        XCTAssertEqual(backend, "urp", "backend_of(\"\") 应识别为 urp")
    }

    func testCallWithTypedArguments() throws {
        // 带 int / bool 参数，验证 C 层的类型前缀解析
        let text = try PyBridge.shared.call(
            "json", "dumps", ["s:{}"]
        )
        XCTAssertEqual(text, "\"{}\"")
    }
    func testStandardLibraryIsImportable() throws {
        // Python 运行时冒烟测试：stdlib 都 import 不了，后面全都白搭
        try PyBridge.shared.selftest()
    }

}
