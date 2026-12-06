import XCTest
@testable import SchedR

/// 我的预约：状态文案与「该状态能做什么」。
///
/// 动作列表必须与上游 `MyReservePage` 一致 —— 给错按钮会让用户在
/// 已完成/违约的预约上点「退座」，服务端只会回一句看不懂的错。
final class MyReserveActionTests: XCTestCase {

    private func reserve(_ status: Int, startMs: Int64 = 0, endMs: Int64 = 0) -> MyReservesView.Reserve {
        MyReservesView.Reserve(
            id: "r1", seatNum: "12", room: "三楼 · 社科一借阅区",
            status: status, startMs: startMs, endMs: endMs
        )
    }

    func testStatusText() {
        XCTAssertEqual(reserve(0).statusText, "待履约")
        XCTAssertEqual(reserve(9).statusText, "待履约")
        XCTAssertEqual(reserve(1).statusText, "使用中")
        XCTAssertEqual(reserve(2).statusText, "已完成")
        XCTAssertEqual(reserve(3).statusText, "暂离中")
        XCTAssertEqual(reserve(5).statusText, "被监督中")
        XCTAssertEqual(reserve(7).statusText, "已取消")
        XCTAssertEqual(reserve(4).statusText, "违约")
        XCTAssertEqual(reserve(8).statusText, "违约")
        XCTAssertEqual(reserve(99).statusText, "状态 99")
    }

    func testPendingReserveCanCancel() {
        XCTAssertEqual(reserve(0).actions.map(\.1), ["cancel"])
        XCTAssertEqual(reserve(9).actions.map(\.1), ["cancel"])
    }

    func testInUseCanSignBackOrLeave() {
        XCTAssertEqual(reserve(1).actions.map(\.1), ["signlongback", "signlongout"])
    }

    func testAwayCanLeave() {
        XCTAssertEqual(reserve(3).actions.map(\.1), ["signlongout"])
        XCTAssertEqual(reserve(5).actions.map(\.1), ["signlongout"])
    }

    func testFinishedAndCancelledHaveNoActions() {
        XCTAssertTrue(reserve(2).actions.isEmpty, "已完成不该有动作")
        XCTAssertTrue(reserve(7).actions.isEmpty, "已取消不该有动作")
        XCTAssertTrue(reserve(4).actions.isEmpty, "违约不该有动作")
    }

    /// 动作名必须是真实接口名（401/303 都靠它区分）
    func testActionNamesMatchRealEndpoints() {
        let names = Set([1, 3, 5].flatMap { reserve($0).actions.map(\.1) })
        XCTAssertTrue(names.isSubset(of: ["signlongback", "signlongout"]))
        XCTAssertTrue(names.contains("signlongout"))
    }

    // MARK: - 时间与时长

    func testDurationUnderOneHour() {
        let r = reserve(0, startMs: 1_000_000, endMs: 1_000_000 + 30 * 60_000)
        XCTAssertEqual(r.durationMinutes, 30)
        XCTAssertEqual(r.durationText, "30 分钟")
    }

    func testDurationWholeHours() {
        // startMs 必须为正：0 表示「接口没给时间」，此时不显示时长
        let r = reserve(0, startMs: 1_000_000, endMs: 1_000_000 + 2 * 60 * 60_000)
        XCTAssertEqual(r.durationText, "2 小时")
    }

    func testDurationWithRemainder() {
        let r = reserve(0, startMs: 1_000_000, endMs: 1_000_000 + 90 * 60_000)
        XCTAssertEqual(r.durationMinutes, 90)
        XCTAssertEqual(r.durationText, "1 小时 30 分")
    }

    /// 没有时间（旧数据/接口没给）时不该显示 0 分钟
    func testDurationEmptyWithoutTimes() {
        XCTAssertEqual(reserve(0).durationText, "")
        XCTAssertEqual(reserve(0).durationMinutes, 0)
    }

    /// 结束早于开始（数据异常）也不显示负数
    func testDurationIgnoresReversedRange() {
        let r = reserve(0, startMs: 2 * 60 * 60_000, endMs: 60 * 60_000)
        XCTAssertEqual(r.durationMinutes, 0)
        XCTAssertEqual(r.durationText, "")
    }

    func testTimeTextFormatsLocalTime() {
        // 1796563800000 = 2026-12-06 21:30（+08:00），与真机响应里的 startTime 一致；
        // 1796565600000 = 22:00，正好 30 分钟
        let r = reserve(0, startMs: 1_796_563_800_000, endMs: 1_796_565_600_000)
        XCTAssertFalse(r.timeText.isEmpty)
        XCTAssertTrue(r.timeText.contains("–"))
    }
}
