import SwiftUI

struct AboutAppView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(uiImage: UIImage(named: "AppIconPreview") ?? UIImage())
                        .resizable()
                        .scaledToFit()
                        .frame(width: 88, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                    Text("TGYou").font(.largeTitle.bold())
                    Text("校园生活，触手可及").foregroundStyle(.secondary)
                    Text(AppInfo.displayVersion).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }
            Section("应用信息") {
                LabeledContent("作者", value: "Hitman")
                LabeledContent("平台", value: "iOS 17 及以上")
                Text("课表、空闲教室、座位预约与校园生活服务。")
                Link("项目主页", destination: URL(string: "https://github.com/hitmannnnnnnn/TGYou")!)
                Link("反馈问题", destination: URL(string: "https://github.com/hitmannnnnnnn/TGYou/issues")!)
            }
            Section("数据") {
                NavigationLink {
                    BackupView()
                } label: {
                    Label("备份与恢复", systemImage: "externaldrive")
                }
            }
            Section {
                Button(role: .destructive) {
                    model.signOut()
                } label: {
                    Label("退出登录并清除本机数据", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
            Section("开源致谢") {
                Link("SchedR 原项目", destination: URL(string: "https://gitee.com/A3238267611/SchedR")!)
                Link("MaShangQu 快递取件", destination: URL(string: "https://github.com/njpemo/MaShangQu-APP")!)
                Text("本项目使用 MIT 许可证，第三方资源遵循各自许可证。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Text("个人开发的非官方客户端，不代表学校或所接入的平台。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("关于此应用")
        .navigationBarTitleDisplayMode(.inline)
    }
}
