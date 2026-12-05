import SwiftUI

/// 考研院校库：院校 / 专业两个维度，支持关键词与「只看双一流」。
///
/// 数据是随包的静态 JSON（936 所院校 / 1671 条专业目录），离线可用。
struct KaoyanView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case offerings = "专业目录"
        case schools = "院校"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .offerings
    @State private var keyword: String = ""
    @State private var onlyDoubleFirst = false
    @State private var catalog = KaoyanCatalog()
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("维度", selection: $tab) {
                ForEach(Tab.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Toggle("只看双一流", isOn: $onlyDoubleFirst)
                .font(.footnote)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)

            if !loaded {
                ProgressView("加载数据…")
                    .frame(maxHeight: .infinity)
            } else if tab == .offerings {
                offeringsList
            } else {
                schoolsList
            }
        }
        .navigationTitle("考研院校库")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $keyword, prompt: tab == .offerings ? "院校 / 专业 / 地区" : "院校 / 地区")
        .task {
            guard !loaded else { return }
            // 350 KB JSON 解析几十毫秒，放后台避免首帧卡顿
            DispatchQueue.global(qos: .userInitiated).async {
                let result = KaoyanRepository.load()
                DispatchQueue.main.async {
                    catalog = result
                    loaded = true
                }
            }
        }
    }

    // MARK: - 列表

    private var offeringsList: some View {
        let results = catalog.search(keyword, onlyDoubleFirst: onlyDoubleFirst)
        return List {
            if results.isEmpty {
                ContentUnavailableView(
                    "没有匹配的专业",
                    systemImage: "magnifyingglass",
                    description: Text("换个关键词试试，或关掉「只看双一流」")
                )
            } else {
                Section("\(results.count) 个专业") {
                    ForEach(results.prefix(300)) { item in
                        OfferingRow(item: item, school: catalog.schoolInfo(item.school))
                    }
                }
            }
        }
    }

    private var schoolsList: some View {
        let results = catalog.searchSchools(keyword, onlyDoubleFirst: onlyDoubleFirst)
        return List {
            if results.isEmpty {
                ContentUnavailableView(
                    "没有匹配的院校",
                    systemImage: "magnifyingglass",
                    description: Text("换个关键词试试")
                )
            } else {
                Section("\(results.count) 所院校") {
                    ForEach(results) { school in
                        SchoolRow(school: school)
                    }
                }
            }
        }
    }
}

// MARK: - 行

private struct OfferingRow: View {
    let item: KaoyanOffering
    let school: KaoyanSchool?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(item.school)
                    .font(.subheadline.weight(.medium))
                if school?.selfMarking == true { Badge("自划线") }
                if school?.doubleFirstClass == true { Badge("双一流") }
            }

            Text("\(item.majorCode) \(item.majorName)")
                .font(.caption)
                .foregroundStyle(.primary)

            HStack(spacing: 8) {
                if !item.college.isEmpty {
                    Text(item.college).lineLimit(1)
                }
                if !item.degreeType.isEmpty {
                    Text(item.degreeType)
                }
                if !item.region.isEmpty {
                    Text(item.region)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if !item.planned.isEmpty {
                Text(item.planned)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct SchoolRow: View {
    let school: KaoyanSchool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(school.name).font(.subheadline.weight(.medium))
                if school.selfMarking { Badge("自划线") }
                if school.doubleFirstClass { Badge("双一流") }
                if school.hasGraduateSchool { Badge("研究生院") }
            }
            Text([school.region, school.department].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct Badge: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(.quaternary, in: Capsule())
            .foregroundStyle(.secondary)
    }
}

#Preview {
    NavigationStack { KaoyanView() }
}
