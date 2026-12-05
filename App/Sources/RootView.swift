import SwiftUI
import UIKit

/// 顶层容器：未登录显示登录页，已登录显示课表；验证码用 sheet 呈现。
struct RootView: View {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model

        Group {
            if !model.welcome.completed {
                WelcomeView()
            } else if model.isLoggedIn {
                MainTabView()
            } else {
                LoginView()
            }
        }
        .environment(model)
        .preferredColorScheme(AppTheme.resolve(model.settings.themeMode).colorScheme)
        .sheet(isPresented: $model.isCaptchaPresented) {
            CaptchaSheet()
                .environment(model)
        }
        .overlay(alignment: .bottom) {
            if model.isLoggedIn, case .failed(let message) = model.phase {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(message).lineLimit(2)
                }
                .font(.footnote)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.thinMaterial, in: Capsule())
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.phase)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.handleForeground() }
        }
    }
}

/// 验证码输入。教务系统的验证码与会话绑定，「换一张」必须同时重置 Python 侧会话。
struct CaptchaSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            VStack(spacing: 20) {
                if let data = model.captchaImage, let image = UIImage(data: data) {
                    Button {
                        model.refreshCaptcha()
                    } label: {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.none)
                            .scaledToFit()
                            .frame(height: 56)
                            .padding(8)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                } else {
                    ProgressView("获取验证码…")
                        .frame(height: 72)
                }

                TextField("请输入验证码", text: $model.captchaText)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .font(.title3.monospaced())
                    .frame(maxWidth: 200)

                HStack(spacing: 12) {
                    Button("换一张") {
                        model.refreshCaptcha()
                    }
                    .buttonStyle(.bordered)

                    Button("确定") {
                        model.submitCaptcha()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.captchaText.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                Text("点图片也可以换一张")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()
            }
            .padding(.top, 24)
            .padding(.horizontal, 24)
            .navigationTitle("图形验证码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
