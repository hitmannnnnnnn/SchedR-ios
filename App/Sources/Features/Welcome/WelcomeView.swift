import SwiftUI

/// 新手引导的五步。
///
/// 与上游 `WelcomeStep` 一一对应（INTRO / TEACHING / SERVICES / PREFERENCES / READY），
/// 文案按 iOS 版的实际能力写 —— 不说做不到的事（比如「自动汇总作业」在
/// iOS 上是打开学习通网页，不是原生同步）。
enum WelcomeStep: Int, CaseIterable, Identifiable {
    case intro
    case teaching
    case services
    case preferences
    case ready

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .intro: return "欢迎使用 SchedR"
        case .teaching: return "连接教务账户"
        case .services: return "校园服务随时可用"
        case .preferences: return "按你的习惯看课表"
        case .ready: return "设置好了"
        }
    }

    var subtitle: String {
        switch self {
        case .intro:
            return "课程、日程与提醒，一站搞定。"
        case .teaching:
            return "用学校教务系统的学号和密码导入本学期课表。登录需要图形验证码，会当场让你输入。"
        case .services:
            return "学习通、电费、U净、座位预约都在「发现」页。学习通是网页登录，不占用教务账号。"
        case .preferences:
            return "先把这两项定下来，之后也能在「我的」里修改。"
        case .ready:
            return "随时可以在「我的」里重新同步课表或调整设置。"
        }
    }

    var icon: String {
        switch self {
        case .intro: return "sparkles"
        case .teaching: return "graduationcap"
        case .services: return "square.grid.2x2"
        case .preferences: return "slider.horizontal.3"
        case .ready: return "checkmark.seal"
        }
    }

    var next: WelcomeStep? {
        WelcomeStep(rawValue: rawValue + 1)
    }

    var previous: WelcomeStep? {
        WelcomeStep(rawValue: rawValue - 1)
    }

    /// 按钮文案与上游一致：INTRO 是「开始设置」，READY 是「开始使用」
    var primaryTitle: String {
        switch self {
        case .intro: return "开始设置"
        case .ready: return "开始使用"
        default: return "下一步"
        }
    }
}

/// 首次启动的引导。
///
/// 不复述功能清单，只做三件事：说明要准备什么、把两个最常用的偏好问一下、
/// 然后把用户送到登录页。真正的登录仍在 `LoginView` 里做 ——
/// 引导页里再放一套登录表单只会让两条路径的行为不一致。
struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    @State private var step: WelcomeStep = .intro

    var body: some View {
        VStack(spacing: 0) {
            progressBar

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: step.icon)
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.tint)
                        .padding(.top, 24)

                    Text(step.title)
                        .font(.title.weight(.semibold))

                    Text(step.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if step == .preferences {
                        preferencesPanel
                    }

                    if step == .teaching {
                        note(
                            "教务登录用的是学校统一身份认证的账号，密码只加密存在本机。"
                        )
                    }
                    if step == .services {
                        note("这些服务各自登录，互不影响；不登录也不影响看课表。")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
            }

            footer
        }
        .task {
            // 断点续传：上次停在哪一步就回到哪一步
            step = WelcomeStep(rawValue: model.welcome.step) ?? .intro
        }
    }

    // MARK: - 子视图

    private var progressBar: some View {
        HStack(spacing: 6) {
            ForEach(WelcomeStep.allCases) { item in
                Capsule()
                    .fill(item.rawValue <= step.rawValue ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(height: 3)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
    }

    private var preferencesPanel: some View {
        VStack(spacing: 0) {
            Toggle("显示周六、周日", isOn: Binding(
                get: { model.settings.showWeekend },
                set: { value in model.updateSettings { $0.showWeekend = value } }
            ))

            Divider()

            Stepper(
                "学期周数：\(model.weekCount) 周",
                value: Binding(
                    get: { model.weekCount },
                    set: { value in model.updateSettings { $0.termWeeks = value } }
                ),
                in: 1...30
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button {
                advance()
            } label: {
                Text(step.primaryTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)

            HStack {
                if step.previous != nil {
                    Button("上一步") { goBack() }
                        .buttonStyle(.plain)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("跳过") {
                    model.completeWelcome()
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }

    // MARK: - 步骤

    private func advance() {
        guard let next = step.next else {
            model.completeWelcome()
            return
        }
        step = next
        model.setWelcomeStep(next.rawValue)
    }

    private func goBack() {
        guard let previous = step.previous else { return }
        step = previous
        model.setWelcomeStep(previous.rawValue)
    }
}
