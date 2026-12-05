import XCTest
@testable import SchedR

/// 新手引导：进度判定与步骤定义。
///
/// 这块逻辑之前是「写好了但没人调用」（`WelcomeProgress.resolve` 零引用），
/// 所以没有测试。现在接进 AppModel，补上。
final class WelcomeProgressTests: XCTestCase {

    // MARK: - 是否显示

    func testNewUserStartsAtFirstStep() {
        let progress = WelcomeProgress.resolve(
            initialized: false, completed: false, step: 0, hasExistingProfile: false
        )
        XCTAssertFalse(progress.completed)
        XCTAssertEqual(progress.step, 0)
    }

    func testExistingProfileSkipsWelcome() {
        // 重装但数据还在（备份恢复过）：不该再看一遍欢迎页
        let progress = WelcomeProgress.resolve(
            initialized: false, completed: false, step: 0, hasExistingProfile: true
        )
        XCTAssertTrue(progress.completed)
        XCTAssertEqual(progress.step, WelcomeProgress.lastStep)
    }

    func testInitializedUserKeepsSavedStep() {
        let progress = WelcomeProgress.resolve(
            initialized: true, completed: false, step: 2, hasExistingProfile: true
        )
        XCTAssertFalse(progress.completed, "已经在引导里走到第 3 步，就该接着走")
        XCTAssertEqual(progress.step, 2)
    }

    func testCompletedUserStaysCompleted() {
        let progress = WelcomeProgress.resolve(
            initialized: true, completed: true, step: 4, hasExistingProfile: false
        )
        XCTAssertTrue(progress.completed)
    }

    func testStepIsClamped() {
        XCTAssertEqual(
            WelcomeProgress.resolve(
                initialized: true, completed: false, step: 99, hasExistingProfile: false
            ).step,
            WelcomeProgress.lastStep
        )
        XCTAssertEqual(
            WelcomeProgress.resolve(
                initialized: true, completed: false, step: -3, hasExistingProfile: false
            ).step,
            0
        )
    }

    // MARK: - 步骤定义

    func testStepCountMatchesLastStep() {
        // WelcomeProgress.lastStep 是下标上限，必须最后一个步骤的 rawValue
        XCTAssertEqual(WelcomeProgress.lastStep, WelcomeStep.allCases.count - 1)
        XCTAssertEqual(WelcomeStep.allCases.last?.rawValue, WelcomeProgress.lastStep)
    }

    func testStepsChainCorrectly() {
        XCTAssertEqual(WelcomeStep.intro.next, .teaching)
        XCTAssertEqual(WelcomeStep.preferences.next, .ready)
        XCTAssertNil(WelcomeStep.ready.next, "最后一步没有下一步")
        XCTAssertNil(WelcomeStep.intro.previous, "第一步没有上一步")
        XCTAssertEqual(WelcomeStep.ready.previous, .preferences)
    }

    func testEveryStepHasCopyAndIcon() {
        for step in WelcomeStep.allCases {
            XCTAssertFalse(step.title.isEmpty, "\(step) 缺标题")
            XCTAssertFalse(step.subtitle.isEmpty, "\(step) 缺说明")
            XCTAssertFalse(step.icon.isEmpty, "\(step) 缺图标")
            XCTAssertFalse(step.primaryTitle.isEmpty, "\(step) 缺按钮文案")
        }
    }

    func testPrimaryTitles() {
        XCTAssertEqual(WelcomeStep.intro.primaryTitle, "开始设置")
        XCTAssertEqual(WelcomeStep.ready.primaryTitle, "开始使用")
        XCTAssertEqual(WelcomeStep.teaching.primaryTitle, "下一步")
    }

    func testCopyDoesNotPromiseNativeSyncForServices() {
        // iOS 版学习通是网页接入，不能在引导里暗示「原生自动同步作业」
        let services = WelcomeStep.services.subtitle
        XCTAssertTrue(services.contains("网页"), "实际：\(services)")
        XCTAssertFalse(services.contains("自动汇总"), "实际：\(services)")
    }
}
