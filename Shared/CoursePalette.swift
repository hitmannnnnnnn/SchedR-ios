import SwiftUI

/// 课名 → 固定颜色。主 App 的课表网格与 Widget 共用，保证同一个课在两边颜色一致。
enum CoursePalette {
    static func color(for name: String) -> Color {
        var hash: UInt64 = 5381
        for byte in name.utf8 {
            hash = hash &* 33 &+ UInt64(byte)
        }
        let hue = Double(hash % 360) / 360.0
        return Color(hue: hue, saturation: 0.55, brightness: 0.85)
    }
}
