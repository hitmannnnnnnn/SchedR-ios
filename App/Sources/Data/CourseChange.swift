import Foundation

/// 课程异动类型。
enum ChangeType {
    static let added = "added"       // 新增
    static let changed = "changed"   // 调整（时间 / 教室变化）
    static let removed = "removed"   // 取消
}

/// 一次课表同步比对出来的单条异动。
struct CourseChange: Codable, Hashable, Identifiable {
    var type: String
    /// 课程名
    var course: String
    /// 变化明细（渲染用文本，如「周一 3-4节 · 明科楼1309 → 周五 6-7节 · 明理S205」）
    var detail: String
    /// 检测时间戳
    var detectedAt: Int64

    var id: String { "\(type)|\(course)|\(detail)|\(detectedAt)" }
}
