import XCTest
@testable import SchedR

/// 排障导出：裁剪与形态判断。
final class DiagnosticsTests: XCTestCase {

    func testShortTextIsUnchanged() {
        let raw = #"{"courses":[]}"#
        XCTAssertEqual(Diagnostics.trim(raw, limit: 100), raw)
    }

    func testLongTextIsTruncatedWithMarker() {
        let raw = String(repeating: "a", count: 500)
        let trimmed = Diagnostics.trim(raw, limit: 100)
        XCTAssertTrue(trimmed.hasPrefix(String(repeating: "a", count: 100)))
        XCTAssertTrue(trimmed.contains("已截断"))
        XCTAssertTrue(trimmed.contains("500"), "要告诉对面原始长度")
    }

    func testZeroLimitProducesEmpty() {
        XCTAssertEqual(Diagnostics.trim("abc", limit: 0), "")
        XCTAssertEqual(Diagnostics.trim("abc", limit: -1), "")
    }

    func testExactLimitIsNotTruncated() {
        let raw = String(repeating: "x", count: 100)
        XCTAssertEqual(Diagnostics.trim(raw, limit: 100), raw, "正好等于上限不应被裁")
    }

    func testLooksLikeJSON() {
        XCTAssertTrue(Diagnostics.looksLikeJSON(#"{"a":1}"#))
        XCTAssertTrue(Diagnostics.looksLikeJSON("  {\"a\":1}\n"))
        XCTAssertFalse(Diagnostics.looksLikeJSON("登录响应（未通过）："))
        XCTAssertFalse(Diagnostics.looksLikeJSON("{}extra"))
        XCTAssertFalse(Diagnostics.looksLikeJSON(""))
    }

    func testPrivacyNoteMentionsSensitiveFields() {
        // 这段文案是要给用户看的，别在改动中把提醒删掉
        XCTAssertTrue(Diagnostics.privacyNote.contains("学号"))
        XCTAssertTrue(Diagnostics.privacyNote.contains("姓名"))
    }
}
