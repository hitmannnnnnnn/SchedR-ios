import SwiftUI

/// 外观模式：与设置里的 `themeMode` 字符串一一对应。
///
/// 取值和上游一致（`system` / `light` / `dark`），不给默认值兜底成别的字符串，
/// 免得老数据读出来后行为变化。
enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    /// 对应的 SwiftUI 配色方案；`system` 返回 nil 表示不强制。
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// 从设置里的字符串解析。未知值按「跟随系统」处理。
    static func resolve(_ raw: String) -> AppTheme {
        AppTheme(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .system
    }
}
