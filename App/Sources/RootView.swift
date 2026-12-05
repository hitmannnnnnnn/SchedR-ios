import SwiftUI

/// 顶层容器。原 App 是底部 5 个 Tab（对应 Compose 的 NavigationBar + resolveTabs）。
/// Phase 0 只做骨架，用来验证 CI 构建链路是否通。
struct RootView: View {
    var body: some View {
        TabView {
            PlaceholderScreen(title: "日程", systemImage: "calendar.day.timeline.left")
                .tabItem { Label("日程", systemImage: "calendar.day.timeline.left") }

            PlaceholderScreen(title: "发现", systemImage: "sparkles")
                .tabItem { Label("发现", systemImage: "sparkles") }

            PlaceholderScreen(title: "我的", systemImage: "person.crop.circle")
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
    }
}

struct PlaceholderScreen: View {
    let title: String
    let systemImage: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                title,
                systemImage: systemImage,
                description: Text("Phase 0 占位页，用于验证构建链路")
            )
            .navigationTitle(title)
        }
    }
}

#Preview {
    RootView()
}
