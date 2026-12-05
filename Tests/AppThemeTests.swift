import SwiftUI
import XCTest
@testable import SchedR

/// 外观模式解析。
///
/// 取值必须与设置里的 `themeMode` 字符串完全一致（system / light / dark），
/// 否则老数据读出来会落到默认值、用户会以为设置丢了。
final class AppThemeTests: XCTestCase {

    func testResolveKnownValues() {
        XCTAssertEqual(AppTheme.resolve("system"), .system)
        XCTAssertEqual(AppTheme.resolve("light"), .light)
        XCTAssertEqual(AppTheme.resolve("dark"), .dark)
    }

    func testResolveTrimsWhitespace() {
        XCTAssertEqual(AppTheme.resolve("  dark "), .dark)
    }

    func testResolveUnknownFallsBackToSystem() {
        XCTAssertEqual(AppTheme.resolve(""), .system)
        XCTAssertEqual(AppTheme.resolve("auto"), .system, "未识别的值按跟随系统处理")
        XCTAssertEqual(AppTheme.resolve("DARK"), .system, "大小写不匹配也算未识别")
    }

    func testColorSchemeMapping() {
        XCTAssertNil(AppTheme.system.colorScheme, "跟随系统时不能强制")
        XCTAssertEqual(AppTheme.light.colorScheme, .light)
        XCTAssertEqual(AppTheme.dark.colorScheme, .dark)
    }

    func testRawValuesMatchSettingsStrings() {
        XCTAssertEqual(AppTheme.system.rawValue, "system")
        XCTAssertEqual(AppTheme.light.rawValue, "light")
        XCTAssertEqual(AppTheme.dark.rawValue, "dark")
        XCTAssertEqual(AppTheme.allCases.count, 3)
    }

    func testRoundTripThroughSettingsString() {
        for theme in AppTheme.allCases {
            XCTAssertEqual(AppTheme.resolve(theme.rawValue), theme)
        }
    }
}
