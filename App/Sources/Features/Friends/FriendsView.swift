import SwiftUI

/// 好友课表：列表 + 添加 + 我的好友码。
struct FriendsView: View {
    @State private var store = FriendsStore()
    @State private var friends: [Friend] = []
    @State private var showingAdd = false
    @State private var myCode = ""
    @State private var message: String?

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("我的好友码")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(myCode)
                            .font(.title3.monospaced())
                            .tracking(2)
                    }
                    Spacer()
                    Button {
                        UIPasteboard.general.string = myCode
                        message = "已复制好友码"
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                }
            } footer: {
                Text("把码报给同学，方便他记住你是谁。课表能不能看，取决于对方愿不愿意给你教务账号。")
            }

            if let message {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if friends.isEmpty {
                Section {
                    ContentUnavailableView(
                        "还没有好友",
                        systemImage: "person.2",
                        description: Text("点右上角加号，用对方的教务账号抓一份课表")
                    )
                }
            } else {
                Section("好友（\(friends.count)）") {
                    ForEach(friends) { friend in
                        if friend.hasSchedule {
                            NavigationLink {
                                FriendScheduleView(friend: friend)
                            } label: {
                                friendRow(friend)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    delete(friend)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        } else {
                            friendRow(friend)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        delete(friend)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            }
        }
        .navigationTitle("好友课表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddFriendView { friend in
                store.upsert(friend)
                reload()
                message = "已添加 \(friend.nickname)"
            }
        }
        .task { reload() }
    }

    private func reload() {
        friends = store.list()
        myCode = store.myCode()
    }

    private func delete(_ friend: Friend) {
        store.remove(id: friend.id)
        reload()
    }

    private func friendRow(_ friend: Friend) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(friend.nickname.isEmpty ? friend.account : friend.nickname)
                    .font(.subheadline.weight(.medium))
                if !friend.code.isEmpty {
                    Text(friend.code)
                        .font(.system(size: 9).monospaced())
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if friend.hasSchedule {
                    Text("\(friend.courses.count) 节")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("未抓取")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            Text(friend.account)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// 添加好友：用对方的教务账号抓一次课表。
struct AddFriendView: View {
    @Environment(\.dismiss) private var dismiss

    let onSaved: (Friend) -> Void

    @State private var account = ""
    @State private var password = ""
    @State private var nickname = ""
    @State private var code = ""
    // 不要写死下标：学校预设从 2 个减到 1 个时，schoolPresets[1] 会越界崩溃。
    // 用 first + 兜底常量，以后加减预设都不会在初始化时炸。
    @State private var baseUrl =
        schoolPresets.first?.baseUrl ?? SchedRDefaults.defaultBaseURL
    @State private var working = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("学校", selection: $baseUrl) {
                        ForEach(schoolPresets) { preset in
                            Text(preset.name).tag(preset.baseUrl)
                        }
                    }
                    TextField("对方学号", text: $account)
                        .keyboardType(.asciiCapable)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("对方密码", text: $password)
                    TextField("备注名（可留空）", text: $nickname)
                    TextField("好友码（可留空）", text: $code)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                } footer: {
                    Text("密码会加密后存在本机，仅用于以后重新抓课表。需要图形验证码的学校（如 URP）不支持。")
                }

                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        add()
                    } label: {
                        HStack {
                            Spacer()
                            if working { ProgressView().padding(.trailing, 6) }
                            Text(working ? "正在抓取…" : "抓取课表")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(working || account.isEmpty || password.isEmpty)
                }
            }
            .navigationTitle("添加好友")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func add() {
        guard !working else { return }
        working = true
        errorText = nil

        let base = baseUrl
        let acc = account
        let pwd = password
        let nick = nickname
        let friendCode = code

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let friend = try FriendFetcher.fetch(
                    baseUrl: base, account: acc, password: pwd,
                    code: friendCode, nickname: nick
                )
                DispatchQueue.main.async {
                    working = false
                    onSaved(friend)
                    dismiss()
                }
            } catch {
                DispatchQueue.main.async {
                    working = false
                    errorText = (error as? LocalizedError)?.errorDescription ?? "抓取失败"
                }
            }
        }
    }
}
