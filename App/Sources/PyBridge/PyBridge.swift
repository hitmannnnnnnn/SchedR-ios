import Foundation

enum PyBridgeError: Error, LocalizedError, Equatable {
    case missingResources(String)
    case python(String)
    case badReturn

    var errorDescription: String? {
        switch self {
        case .missingResources(let what):
            return "App 包里找不到 \(what)"
        case .python(let message):
            return "Python 错误：\(message)"
        case .badReturn:
            return "Python 返回值无法转换"
        }
    }

    /// 对应 Android 侧 `NEED_CAPTCHA` 的控制流信号。
    var isNeedCaptcha: Bool {
        if case .python(let message) = self {
            return message.contains("NEED_CAPTCHA")
        }
        return false
    }
}

/// Kotlin ↔ Python 那 34 处 `callAttr` 的 Swift 对应实现。
///
/// 设计要点（与 Kotlin 侧保持一致）：
///  · 所有调用走**单条串行队列** —— CPython 有 GIL，并发调用会互相拖慢甚至死锁；
///  · 返回值统一是 JSON 字符串（个别函数返回 bytes / bool，另有入口）；
///  · 异常转成 `PyBridgeError.python`，`NEED_CAPTCHA` 用 `isNeedCaptcha` 判断。
final class PyBridge {
    /// 必须与 `scripts/fetch-python.sh` 里的 `PY_VER` 一致 —— 用来拼
    /// `pyhome/lib/python<版本>/lib-dynload-sim` 这个路径。
    static let pythonMinor = "3.12"

    static let shared = PyBridge()

    private let queue = DispatchQueue(label: "com.schedr.python", qos: .userInitiated)
    private let lock = NSLock()
    private var started = false

    private init() {}

    // MARK: - 生命周期

    /// 启动解释器。可重复调用，只有第一次真正生效。
    func start() throws {
        lock.lock()
        defer { lock.unlock() }
        if started { return }

        guard let resourceRoot = Bundle(for: PyBridge.self).resourceURL else {
            throw PyBridgeError.missingResources("resourceURL")
        }
        let home = resourceRoot.appendingPathComponent("pyhome").path
        let appModules = resourceRoot.appendingPathComponent("python").path

        // 扩展模块（math / _hashlib / _ssl …）是平台相关的：
        //   真机   → lib-dynload/*-iphoneos.so
        //   模拟器 → lib-dynload-sim/*-iphonesimulator.so
        // 打包时两份都带上，这里按构建目标决定要不要把模拟器那份加进 PYTHONPATH。
        // （PYTHONPATH 在 sys.path 里排在标准库之前，所以能盖过 lib-dynload。）
        var searchPath = appModules
        #if targetEnvironment(simulator)
        searchPath += ":" + resourceRoot
            .appendingPathComponent("pyhome/lib/python\(Self.pythonMinor)/lib-dynload-sim").path
        #endif

        let code: Int32 = home.withCString { homePtr in
            searchPath.withCString { modulesPtr in
                schedr_py_start(homePtr, modulesPtr)
            }
        }
        guard code == 0 else { throw PyBridgeError.python(lastError()) }
        started = true
    }

    var isStarted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    /// CPython 版本串，例如 "3.12.11 (main, ...)"。
    var version: String {
        guard let raw = schedr_py_version() else { return "" }
        return String(cString: raw)
    }


    /// 自检：尝试 import 一批 stdlib 模块。
    ///
    /// 表面上没有调用方，实际由 `PythonBridgeTests.testStandardLibraryIsImportable`
    /// 使用 —— 这是「Python 运行时是否正常」的第一个报警器，
    /// 不能因为源码里搜不到就删掉。
    func selftest() throws {
        try start()
        guard schedr_py_selftest() == 0 else {
            throw PyBridgeError.python(lastError())
        }
    }

    // MARK: - 调用

    /// 调用 `module.function(*args)`，返回值转成字符串。
    ///
    /// 参数用类型前缀标注，与 C 层约定一致：
    ///   "s:文本" → str，"i:42" → int，"b:1" → bool。
    func call(_ module: String, _ function: String, _ args: [String] = []) throws -> String {
        try start()
        return try queue.sync {
            var cStrings: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
            defer { cStrings.forEach { if let pointer = $0 { free(pointer) } } }

            let pointers: [UnsafePointer<CChar>?] = cStrings.map { entry in
                entry.map { UnsafePointer($0) }
            }

            let result: UnsafeMutablePointer<CChar>? = module.withCString { modulePtr in
                function.withCString { functionPtr in
                    pointers.withUnsafeBufferPointer { buffer in
                        schedr_py_call(modulePtr, functionPtr, buffer.baseAddress, Int32(args.count))
                    }
                }
            }

            guard let result else {
                throw PyBridgeError.python(lastError())
            }
            defer { schedr_py_free(result) }
            return String(cString: result)
        }
    }

    /// 调用返回 bytes 的函数（验证码 JPEG）。
    func callBytes(
        _ module: String, _ function: String, _ args: [String] = []
    ) throws -> Data {
        try start()
        return try queue.sync {
            var cStrings: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
            defer { cStrings.forEach { if let pointer = $0 { free(pointer) } } }

            let pointers: [UnsafePointer<CChar>?] = cStrings.map { entry in
                entry.map { UnsafePointer($0) }
            }

            var length: Int = 0
            let raw: UnsafeMutablePointer<UInt8>? = module.withCString { modulePtr in
                function.withCString { functionPtr in
                    pointers.withUnsafeBufferPointer { buffer in
                        schedr_py_call_bytes(
                            modulePtr, functionPtr, buffer.baseAddress,
                            Int32(args.count), &length
                        )
                    }
                }
            }
            guard let raw else {
                throw PyBridgeError.python(lastError())
            }
            defer { schedr_py_free(raw) }
            return Data(bytes: raw, count: length)
        }
    }

    // MARK: - 私有

    private func lastError() -> String {
        guard let raw = schedr_py_last_error() else { return "unknown" }
        let text = String(cString: raw)
        return text.isEmpty ? "unknown" : text
    }
}
