import SwiftUI

/// 空闲教室：选教学楼 + 周次，逐间逐节看占用情况。
///
/// 数据来自 Python 侧 `urp_bridge.fetch_free_classroom`（先读入口页表单再提交），
/// 因为 URP 各校部署差异很大，本机无法验证具体字段，所以：
///   · 解析失败时把原始响应摊在界面上（可复制），而不是显示一张空表；
///   · 列名、楼栋名全部用教务页面自己给的值，不写死。
struct FreeClassroomView: View {
    @Environment(AppModel.self) private var model

    @State private var buildings: [FreeClassroomRepository.Building] = []
    @State private var buildingValue = ""
    @State private var week = 0
    @State private var page = FreeClassroomRepository.Page()
    @State private var loading = false
    @State private var loadingBuildings = false
    @State private var message = ""
    @State private var messageIsError = false
    @State private var onlyFree = false
    @State private var query = ""
    @State private var copied = false

    private var filteredRows: [FreeClassroomRepository.Row] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return page.rows.filter { row in
            if !text.isEmpty && !row.room.localizedCaseInsensitiveContains(text) { return false }
            if onlyFree && row.occupied.allSatisfy({ $0 }) { return false }
            return true
        }
    }

    var body: some View {
        List {
            conditionSection
            if !message.isEmpty {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(messageIsError ? .red : .secondary)
                }
            }
            if page.needsLogin {
                Section {
                    Button {
                        model.reloginWithSavedCredentials()
                    } label: {
                        Label("需要重新登录教务系统", systemImage: "person.badge.key")
                    }
                } footer: {
                    Text("用保存的账号密码重新登录一次教务，成功后回到本页再查。")
                }
            }
            if page.ok {
                resultSection
            }
            diagnosticsSection
        }
        .navigationTitle("空闲教室")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "教室名称或代码")
        .task { await loadBuildings() }
    }

    // MARK: - 条件

    private var conditionSection: some View {
        Section {
            HStack {
                Picker("教学楼", selection: $buildingValue) {
                    Text("不限").tag("")
                    ForEach(buildings) { item in
                        Text(item.label).tag(item.value)
                    }
                }
                .pickerStyle(.menu)
                if loadingBuildings {
                    ProgressView().controlSize(.mini)
                }
            }
            Stepper(
                week == 0 ? "周次：默认" : "周次：第 \(week) 周",
                value: $week, in: 0...max(model.weekCount, 1)
            )
            Toggle("只看还有空位的教室", isOn: $onlyFree)
            Button {
                Task { await load() }
            } label: {
                HStack {
                    Text(loading ? "查询中…" : "查询")
                    if loading { Spacer(); ProgressView().controlSize(.mini) }
                }
            }
            .disabled(loading)
        } header: {
            Text("条件")
        } footer: {
            Text("教学楼清单来自教务「空闲教室」页的下拉框；取不到时说明入口页没打开，可在下方「原始响应」里看到每一步的结果。")
        }
    }

    // MARK: - 结果

    private var resultSection: some View {
        Section {
            if page.rows.isEmpty {
                Text("这次查询没有返回教室行")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredRows) { row in
                    rowView(row)
                }
            }
        } header: {
            HStack {
                Text("教室（\(filteredRows.count) / \(page.classroomCount) 间）")
                Spacer()
                Text("■ 占用　□ 空闲").font(.caption2).foregroundStyle(.secondary)
            }
        } footer: {
            Text(columnsLine)
        }
    }

    private func rowView(_ row: FreeClassroomRepository.Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(row.room).font(.subheadline.weight(.semibold))
                if !row.building.isEmpty {
                    Text(row.building).font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 4) {
                ForEach(Array(row.cells.enumerated()), id: \.offset) { index, text in
                    cell(text: text, index: index)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func cell(text: String, index: Int) -> some View {
        let occupied = !FreeClassroomRepository.isFree(text)
        return RoundedRectangle(cornerRadius: 5)
            .fill(occupied ? Color.accentColor : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(occupied ? Color.clear : Color.secondary.opacity(0.55), lineWidth: 1)
            )
            .overlay(
                Text(tag(index))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(occupied ? Color.white : Color.secondary)
                    .minimumScaleFactor(0.8)
                    .lineLimit(1)
            )
            .frame(height: 20)
    }

    /// 列标签里的节次数字；没有数字就退回列序号（不猜含义）。
    private func tag(_ index: Int) -> String {
        guard index < page.columns.count else { return "\(index + 1)" }
        let label = page.columns[index]
        var digits = ""
        for character in label {
            if character.isNumber {
                digits.append(character)
            } else if !digits.isEmpty {
                break
            }
        }
        return digits.isEmpty ? "\(index + 1)" : digits
    }

    private var columnsLine: String {
        guard !page.columns.isEmpty else { return "" }
        return "列：" + page.columns.enumerated()
            .map { "\($0.offset + 1). \($0.element)" }
            .joined(separator: "　")
    }

    // MARK: - 排障

    @ViewBuilder
    private var diagnosticsSection: some View {
        if !page.diagnostics.isEmpty {
            Section {
                Text(page.diagnostics)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = page.diagnostics
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制原始响应（排障）", systemImage: "doc.on.doc")
                }
            } header: {
                Text("原始响应（排障）")
            } footer: {
                Text("教务接口没有公开文档，字段名各家不同。查询不成功时把这段发出来，就能直接定位是入口路径、表单字段还是返回结构不一致。")
            }
        }
    }

    // MARK: - 动作

    private func loadBuildings() async {
        guard buildings.isEmpty, !loadingBuildings else { return }
        loadingBuildings = true
        let result = await Task.detached(priority: .userInitiated) {
            FreeClassroomRepository().buildings()
        }.value
        buildings = result.buildings
        loadingBuildings = false
        if buildings.isEmpty && !result.note.isEmpty {
            page = result
            message = result.note
            messageIsError = true
        } else if !buildings.isEmpty {
            page.diagnostics = result.diagnostics
        }
    }

    private func load() async {
        loading = true
        message = ""
        copied = false
        let value = buildingValue
        let targetWeek = week
        let result = await Task.detached(priority: .userInitiated) {
            FreeClassroomRepository().fetch(building: value, week: targetWeek)
        }.value
        page = result
        loading = false
        messageIsError = !result.ok
        if !result.ok { message = result.note }
        if !result.buildings.isEmpty && buildings.isEmpty {
            buildings = result.buildings
            if buildingValue.isEmpty, let first = buildings.first {
                buildingValue = first.value
            }
        }
    }
}
