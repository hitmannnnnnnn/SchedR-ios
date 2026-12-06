import Foundation

/// App 版本信息。
///
/// 显示的版本号来自 `Info.plist`（由 `project.yml` 写入），不是硬编码常量——
/// 硬编码的版本号迟早和打包出来的不一致，用户报 bug 时反而误导。
enum AppInfo {

    /// 「2.1.64 (86)」；取不到时给「未知版本」
    static var displayVersion: String {
        let version = shortVersion ?? "未知版本"
        guard let build else { return version }
        return "\(version) (\(build))"
    }

    static var shortVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    /// 界面上的一行说明，附带后端类型，方便报 bug 时一眼确认环境
    static func detailLine() -> String {
        let symbols = Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String
        let build = displayVersion
        let executable = symbols ?? "SchedR"
        return "\(executable) \(build) · iOS \(UIDeviceInfo.systemVersion)"
    }
}

/// `UIDevice` 的最小封装，避免在 Shared 里直接依赖 UIKit。
enum UIDeviceInfo {
    static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }
}
