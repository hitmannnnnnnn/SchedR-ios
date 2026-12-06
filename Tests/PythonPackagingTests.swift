import XCTest
@testable import SchedR

/// 内嵌 Python 的**打包布局**检查。
///
/// 为什么单独一个文件：真机上 `No module named 'math'` 这个 bug 的根因不是代码，
/// 而是打包时放错了架构的扩展模块（`*-iphonesimulator.so` 打进了真机包）。
/// 单元测试跑在模拟器上，**发现不了这种问题** —— 所以这里直接检查 bundle 里的
/// 目录结构与文件名后缀，把「包发出去之前就该失败」的条件写成断言。
final class PythonPackagingTests: XCTestCase {

    private var stdlib: URL? {
        Bundle(for: PyBridge.self).resourceURL?
            .appendingPathComponent("pyhome/lib/python\(PyBridge.pythonMinor)")
    }

    func testDeviceDynloadContainsIPhoneOSBinaries() throws {
        let directory = try XCTUnwrap(
            stdlib?.appendingPathComponent("lib-dynload"),
            "bundle 里没有 pyhome/lib/python*/lib-dynload"
        )
        let contents = (try? FileManager.default.contentsOfDirectory(
            atPath: directory.path
        )) ?? []
        let device = contents.filter { $0.contains("-iphoneos.so") }
        XCTAssertGreaterThanOrEqual(
            device.count, 10,
            """
            真机 lib-dynload 里 iphoneos 扩展模块太少（\(device.count) 个）。
            这就是真机上 import math 失败的原因：放进去的是模拟器二进制。
            """
        )

        let simulatorInDeviceDir = contents.filter { $0.contains("-iphonesimulator.so") }
        XCTAssertTrue(
            simulatorInDeviceDir.isEmpty,
            "lib-dynload 里混进了模拟器二进制：\(simulatorInDeviceDir.prefix(3))"
        )
    }

    func testSimulatorDynloadIsPresentForTests() throws {
        let directory = try XCTUnwrap(
            stdlib?.appendingPathComponent("lib-dynload-sim"),
            "bundle 里没有 lib-dynload-sim：模拟器测试会 import 不到扩展模块"
        )
        let contents = (try? FileManager.default.contentsOfDirectory(
            atPath: directory.path
        )) ?? []
        XCTAssertGreaterThanOrEqual(contents.filter { $0.contains("-iphonesimulator.so") }.count, 10)
    }

    /// 真正 import 一遍扩展模块：只看文件名不够，加载失败才是真失败。
    func testExtensionModulesImport() throws {
        let probe = try PyBridge.shared.call("urp_bridge", "import_probe")
        let failures = probe
            .split(separator: ",")
            .filter { !$0.hasSuffix("=ok") }
        XCTAssertTrue(
            failures.isEmpty,
            "这些扩展模块在模拟器上导入失败：\(failures.joined(separator: " | "))"
        )
    }
}
