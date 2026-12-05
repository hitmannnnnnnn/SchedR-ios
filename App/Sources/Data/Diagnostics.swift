import Foundation

/// 排障用的响应裁剪。
///
/// 把原始 JSON 复制给开发者核对字段名时，必须：
///  · 限制长度（整份课表可能上百 KB，剪贴板/聊天窗口放不下）
///  · 明确标出被截断，避免对面以为数据就到这儿
enum Diagnostics {

    static let defaultLimit = 8000

    static func trim(_ raw: String, limit: Int = defaultLimit) -> String {
        guard limit > 0 else { return "" }
        guard raw.count > limit else { return raw }
        let head = raw.prefix(limit)
        return head + "\n…（已截断，原始长度 \(raw.count) 字符）"
    }

    /// 粗判一段文本像不像 JSON 对象，用于给出「这不是 JSON」的提示
    static func looksLikeJSON(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") && trimmed.hasSuffix("}")
    }

    /// 提醒文案：导出原始响应前要告诉用户里面有什么
    static let privacyNote = """
    原始课表 JSON 里通常含姓名、学号、班级、任课教师。\
    发给别人之前请先自行删除这些字段。
    """
}
