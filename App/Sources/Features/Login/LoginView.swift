import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var model

    @State private var account: String = ""
    @State private var password: String = ""
    @State private var baseUrl: String =
        schoolPresets.first?.baseUrl ?? SchedRDefaults.defaultBaseURL

    private var isSyncing: Bool {
        if case .syncing = model.phase { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("学号", text: $account)
                        .textContentType(.username)
                        .keyboardType(.asciiCapable)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                } header: {
                    Text("教务账户")
                } footer: {
                    Text("账号密码只保存在本机，用 Keychain 保护的密钥加密；不上传任何服务器。")
                }

                Section("教务系统") {
                    Picker("学校", selection: $baseUrl) {
                        ForEach(schoolPresets) { preset in
                            Text(preset.name).tag(preset.baseUrl)
                        }
                    }
                    if let preset = schoolPresets.first(where: { $0.baseUrl == baseUrl }) {
                        LabeledContent("入口", value: preset.short).font(.footnote)
                        Text(preset.note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if case .failed(let message) = model.phase {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                Section {
                    Button {
                        model.login(account: account, password: password, baseUrl: baseUrl)
                    } label: {
                        HStack {
                            Spacer()
                            if isSyncing {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Text(isSyncing ? "同步中…" : "登录并同步课表")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(isSyncing || account.isEmpty || password.isEmpty)
                }
            }
            .navigationTitle("SchedR")
            .scrollDismissesKeyboard(.interactively)
        }
    }
}

#Preview {
    LoginView().environment(AppModel())
}
