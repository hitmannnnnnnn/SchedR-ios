import SwiftUI
import UIKit

/// 空闲教室查询：选日期 + 选教学楼 → 立刻查，结果两种看法（按教室 / 按节次）。
///
/// 数据本身来自教务「自习查询 → 空闲教室查询」页，服务端给的就是空闲教室，
/// 所以这里不画「占用」状态，也不做「只看有空位」这种没有意义的开关。
struct FreeClassroomView: View {

    private enum DayChoice: Int, CaseIterable, Identifiable {
        case today, tomorrow, after, custom

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .today: return "今天"
            case .tomorrow: return "明天"
            case .after: return "后天"
            case .custom: return "自选"
            }
        }
    }

    private enum Mode: Int, CaseIterable, Identifiable {
        case byRoom, bySection

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .byRoom: return "按教室"
            case .bySection: return "按节次"
            }
        }
    }

    private struct RoomGroup: Identifiable {
        let id: String
        let name: String
        let rows: [FreeClassroom.RoomRow]
    }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = Date()
    @State private var fetchedAt: Date?
    @State private var cacheRefreshRevision = 0
    @State private var forceNextQuery = false

    @State private var day: DayChoice = .today
    @State private var customDate = Date()
    @State private var buildingValue = ""
    @State private var campusValue = "02"
    @State private var mode: Mode = .byRoom
    @State private var query = ""
    @State private var page = FreeClassroom.Page()
    @State private var loading = false
    @State private var message = ""
    @State private var awaitingRelogin = false
    @State private var copied = false
    @State private var selectedPeriods: Set<Int> = []
    @State private var draftPeriods: Set<Int> = []
    @State private var showingPeriods = false
    @State private var cachedRows: [FreeClassroom.RoomRow] = []
    @State private var savedBuildings: [FreeClassroom.Building] = []

    var body: some View {
        Group {
            if page.needsLogin { loginGate } else { queryContent }
        }
        .navigationTitle(page.needsLogin ? "重新登录" : "空闲教室")
        .navigationBarTitleDisplayMode(.inline)
        // 日期或教学楼一变就重查：用户要求「选完之后立刻自动刷新」
        .task(id: reloadKey) { await load() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) {
            clock = $0
            if let fetchedAt, !loading, $0.timeIntervalSince(fetchedAt) >= ClassroomQueryCache.lifetime {
                cacheRefreshRevision += 1
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { clock = Date() }
        }
        .onChange(of: campusValue) { _, _ in
            buildingValue = FreeClassroom.selectedBuilding(in: savedBuildings, campus: campusValue, current: "")
        }
        .onChange(of: day) { _, choice in
            if choice == .custom && selectedPeriods.isEmpty { selectedPeriods = [1] }
        }
        .sheet(isPresented: $showingPeriods) { periodPicker }
        .onChange(of: model.phase) { _, newValue in
            if case .failed = newValue {
                awaitingRelogin = false
                if page.needsLogin { message = newValue.message }
            }
        }
        .onChange(of: model.isCaptchaPresented) { _, presented in
            if !presented && !model.phase.isSyncing { awaitingRelogin = false }
        }
        .onChange(of: model.sessionRevision) { _, _ in
            awaitingRelogin = false
            page.needsLogin = false
            forceNextQuery = true
        }
    }

    private var queryContent: some View {
        List {
            conditionSection
            statusSection
            resultSection
            if !loading {
                let uncertain = page.sections.filter { $0.rooms.contains { $0.buildingName.hasSuffix("归属待确认") } }
                if !uncertain.isEmpty {
                    Section("归属待确认") {
                        ForEach(uncertain) { section in
                            VStack(alignment: .leading) {
                                Text(section.title)
                                Text(roomList(section.rooms.filter { $0.buildingName.hasSuffix("归属待确认") }))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            diagnosticsSection
        }
        .searchable(text: $query, prompt: "教室号")
        .refreshable { await load(forceRefresh: true) }
    }

    private var loginGate: some View {
        ContentUnavailableView {
            Label("需要重新登录教务系统", systemImage: "person.badge.key")
        } description: {
            Text("请输入验证码完成重新登录，登录成功后自动进入空闲教室查询。")
            if !message.isEmpty { Text(message) }
        } actions: {
            Button(awaitingRelogin ? "正在登录…" : "确认重新登录") {
                awaitingRelogin = model.reloginWithSavedCredentials(requireCaptcha: true)
                if !awaitingRelogin { message = model.phase.message }
            }
            .buttonStyle(.borderedProminent)
            .disabled(awaitingRelogin || model.phase.isSyncing)
        }
    }

    // MARK: - 条件

    private var conditionSection: some View {
        Section {
            Picker("日期", selection: $day) {
                ForEach(DayChoice.allCases) { choice in
                    Text(label(for: choice)).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            Picker("校区", selection: $campusValue) {
                Text("东区").tag("02")
                Text("西区").tag("01")
            }

            if day == .custom {
                DatePicker("选择日期", selection: $customDate, displayedComponents: .date)
                LabeledContent("教学周", value: customWeek > 0
                    ? "第\(customWeek)周\(!model.settings.hasTermStart(for: queryTerm) ? "（按课表起始日推算）" : "")"
                    : "所选日期早于学期起始日")

            }

            Button {
                draftPeriods = selectedPeriods
                showingPeriods = true
            } label: {
                LabeledContent("节次", value: periodSelectionText)
            }
            .foregroundStyle(.primary)

            if buildingOptions.isEmpty {
                LabeledContent("教学楼", value: "加载中…")
            } else {
                Picker("教学楼", selection: $buildingValue) {
                    ForEach(["02", "01"].filter { campus in
                        buildingOptions.contains { $0.campus == campus }
                    }, id: \.self) { campus in
                        Section(campus == "02" ? "东区" : "西区") {
                            ForEach(buildingOptions.filter { $0.campus == campus }) { item in
                                Text(item.name).tag(item.value)
                            }
                        }
                    }
                    ForEach(buildingOptions.filter { $0.campus.isEmpty }) { item in
                        Text(item.name).tag(item.value)
                    }
                }
            }

            Picker("显示", selection: $mode) {
                ForEach(Mode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("条件")
        } footer: {
            if let fetchedAt {
                Text("更新于 \(fetchedAt.formatted(date: .omitted, time: .shortened)) · 缓存1小时")
            }
            Text("\(dateText) · \(buildingName)\(loading || page.sections.isEmpty ? "" : " · \(day == .custom ? "同时空闲" : "空闲") \(rows.count) 间")")
            if !selectedPeriods.isEmpty {
                Text(day == .custom ? "所选节次须同时空闲，其他节次未查询。" : "显示在所选节次均空闲的教室。")
            }
            if !loading && !page.currentBuilding.isEmpty && page.currentBuilding != buildingName {
                Text("教务实际返回的是「\(page.currentBuilding)」——它忽略了教学楼参数，不是你以为的那栋。")
                    .foregroundStyle(.orange)
            }
        }
    }

    private var periodSelectionText: String {
        selectedPeriods.isEmpty ? "全部节次" : selectedPeriods.sorted().map { FreeClassroom.periodLabels[$0 - 1] }.joined(separator: "、")
    }

    private var periodPicker: some View {
        NavigationStack {
            List {
                ForEach(1...10, id: \.self) { period in
                    Button {
                        if draftPeriods.contains(period) { draftPeriods.remove(period) }
                        else { draftPeriods.insert(period) }
                    } label: {
                        HStack {
                            Text(FreeClassroom.periodLabels[period - 1])
                            Spacer()
                            Image(systemName: draftPeriods.contains(period) ? "checkmark.square.fill" : "square")
                        }
                    }
                    .accessibilityLabel(FreeClassroom.periodLabels[period - 1])
                    .accessibilityValue(draftPeriods.contains(period) ? "已勾选" : "未勾选")
                }
            }
            .navigationTitle("选择节次")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingPeriods = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        selectedPeriods = draftPeriods
                        showingPeriods = false
                    }
                    .disabled(day == .custom && draftPeriods.isEmpty)
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - 状态

    @ViewBuilder
    private var statusSection: some View {
        if loading {
            Section {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在查询…")
                        .foregroundStyle(.secondary)
                }
            }
        } else if page.needsLogin {
            Section {
                Button {
                    awaitingRelogin = model.reloginWithSavedCredentials(requireCaptcha: true)
                    if !awaitingRelogin { message = model.phase.message }
                } label: {
                    Label("重新登录教务系统", systemImage: "person.badge.key")
                }
            } footer: {
                Text(awaitingRelogin
                     ? "正在用保存的账号密码登录，成功后本页会自动重新查询。"
                     : "登录成功后本页会自动重新查询，不用再点一次。")
            }
        } else if !message.isEmpty {
            Section {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        } else if !page.note.isEmpty {
            Section {
                Text(page.note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !page.metrics.isEmpty {
                    Text(page.metrics)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - 结果

    @ViewBuilder
    private var resultSection: some View {
        if !loading && !page.sections.isEmpty {
            switch mode {
            case .byRoom:
                ForEach(roomGroups) { group in
                    Section {
                        ForEach(group.rows) { row in roomRow(row) }
                    } header: {
                        Text("\(group.name)（\(group.rows.count)）")
                    }
                }
            case .bySection:
                ForEach(roomGroups) { group in
                    Section {
                        ForEach(sections(in: group.id)) { section in sectionRow(section) }
                    } header: {
                        Text(group.name)
                    }
                }
            }
        }
    }

    private func roomRow(_ row: FreeClassroom.RoomRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.number.isEmpty || row.number == row.room ? row.room : "\(row.number) \(row.room)")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                if row.capacity > 0 {
                    Text("\(row.capacity) 座")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 4) {
                ForEach(1...10, id: \.self) { period in
                    let free = row.isFree(period)
                    Text("\(period)")
                        .font(.system(size: 11, weight: free ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(free ? Color.accentColor.opacity(0.22) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(free ? Color.accentColor : Color.secondary.opacity(0.25),
                                              lineWidth: free ? 0 : 0.8)
                        )
                        .foregroundStyle(free ? Color.accentColor : Color.secondary.opacity(0.35))
                        .accessibilityLabel("第\(period)节，\(free ? "空闲" : (day == .custom && !page.periods.contains(period) ? "未查询" : "未列为空闲"))")
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func sectionRow(_ section: FreeClassroom.Section) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(section.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(section.rooms.count) 间")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(roomList(section.rooms))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func roomList(_ rooms: [FreeClassroom.Entry]) -> String {
        rooms
            .filter { matches($0.room) || matches($0.number) }
            .map { entry in
                let name = entry.number.isEmpty || entry.number == entry.room ? entry.room : "\(entry.number) \(entry.room)"
                return entry.capacity > 0 ? "\(name)(\(entry.capacity))" : name
            }
            .joined(separator: " ")
    }

    // MARK: - 排障

    @ViewBuilder
    private var diagnosticsSection: some View {
        if !page.diagnostics.isEmpty {
            Section {
                Text(page.diagnostics)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = page.diagnostics
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制原始响应（排障）", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            } header: {
                Text("原始响应")
            }
        }
    }

    // MARK: - 数据

    private var rows: [FreeClassroom.RoomRow] {
        FreeClassroom.matchingRows(cachedRows, periods: selectedPeriods).filter { (matches($0.room) || matches($0.number))
            && (!buildingValue.isEmpty && $0.building == buildingValue) }
    }

    private var buildingOptions: [FreeClassroom.Building] {
        return savedBuildings.filter { $0.campus == campusValue }
    }

    private var roomGroups: [RoomGroup] {
        let grouped = Dictionary(grouping: rows, by: \.building)
        var order = buildingOptions.map(\.value).filter { grouped[$0] != nil }
        if grouped[""] != nil { order.append("") }
        return order.compactMap { key in
            guard let groupRows = grouped[key], let first = groupRows.first else { return nil }
            let name = first.buildingName.isEmpty ? "全部教室" : first.buildingName
            return RoomGroup(id: key, name: name, rows: groupRows)
        }
    }

    private var sections: [FreeClassroom.Section] {
        let allowed = Set(rows.map(\.id))
        return page.sections
            .filter { selectedPeriods.isEmpty || selectedPeriods.contains($0.period) }
            .map { section in
                FreeClassroom.Section(period: section.period,
                                      label: section.label,
                                      time: section.time,
                                      rooms: section.rooms.filter {
                                          allowed.contains($0.id)
                                      })
            }
            .filter { !$0.rooms.isEmpty }
    }

    private func sections(in building: String) -> [FreeClassroom.Section] {
        sections.compactMap { section in
            let rooms = section.rooms.filter { $0.building == building }
            guard !rooms.isEmpty else { return nil }
            return FreeClassroom.Section(period: section.period, label: section.label,
                                         time: section.time, rooms: rooms)
        }
    }


    private var queryTerm: TermSpec {
        day == .custom ? TermCalculator.autoTerm(for: effectiveDate) : model.termSpec
    }

    private var customWeek: Int {
        let start = model.settings.termStart(for: queryTerm)
        guard Calendar.current.startOfDay(for: effectiveDate) >= Calendar.current.startOfDay(for: start) else { return 0 }
        return TermCalculator.weekOf(termStart: start, today: effectiveDate)
    }

    private func matches(_ room: String) -> Bool {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !key.isEmpty else { return true }
        return room.uppercased().contains(key)
    }

    private var reloadKey: String {
        "\(day.rawValue)|\(effectiveDateText)|\(campusValue)|\(customWeek)|\(day == .custom ? selectedPeriods.sorted().map(String.init).joined(separator: ",") : "")|\(queryTerm.xnm)|\(queryTerm.term)|\(model.sessionRevision)|\(page.needsLogin)|\(cacheRefreshRevision)"
    }

    private var effectiveDate: Date {
        let calendar = Calendar(identifier: .gregorian)
        switch day {
        case .today: return clock
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: clock) ?? clock
        case .after: return calendar.date(byAdding: .day, value: 2, to: clock) ?? clock
        case .custom: return customDate
        }
    }

    private var effectiveDateText: String {
        Self.dayFormatter.string(from: effectiveDate)
    }

    private var dateText: String {
        let text = effectiveDateText
        let weekday = Self.weekdayFormatter.string(from: effectiveDate)
        return "\(text) \(weekday)"
    }

    private var buildingName: String {
        guard !buildingValue.isEmpty else { return "加载中…" }
        return buildingOptions.first { $0.value == buildingValue }?.name ?? buildingValue
    }

    private func label(for choice: DayChoice) -> String {
        if choice == .custom { return choice.title }
        let calendar = Calendar(identifier: .gregorian)
        let offset = choice == .today ? 0 : (choice == .tomorrow ? 1 : 2)
        let date = calendar.date(byAdding: .day, value: offset, to: clock) ?? clock
        let weekday = Self.weekdayFormatter.string(from: date)
        return "\(choice.title) \(weekday)"
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "EEE"
        return formatter
    }()

    private func load(forceRefresh: Bool = false) async {
        guard !page.needsLogin else { return }
        if day == .custom && selectedPeriods.isEmpty { return }
        loading = true
        message = ""
        let target = effectiveDateText
        let building = campusValue + "|"
        let custom = day == .custom
        let chosen = custom ? selectedPeriods.sorted().map(String.init).joined(separator: ",") : ""
        let term = custom ? "\(queryTerm.xnm)-\(queryTerm.xnm + 1)-\(queryTerm.term)-1" : ""
        let period = custom ? selectedPeriods.reduce(0) { $0 | (1 << $1) } : 0
        let week = day == .today ? 0 : customWeek
        let requestedPage = 1
        let requestIdentity = reloadKey
        let cacheKey = ClassroomQueryCache.Key(school: model.settings.baseUrl,
            account: model.settings.account, campus: campusValue, date: target,
            period: period, week: custom ? week : 0, page: requestedPage, term: term)
        let force = forceRefresh || forceNextQuery
        forceNextQuery = false
        do {
            // 合并连续的日期、校区、楼栋联动变更。
            try await Task.sleep(for: .milliseconds(250))
            let prepared = try await ClassroomQueryGate.shared.run {
                try Task.checkCancellation()
                let snapshot = try await ClassroomQueryCache.shared.fetch(key: cacheKey, force: force) {
                    try await Task.detached(priority: .userInitiated) {
                        try FreeClassroomRepository().fetch(building: building, date: target,
                            period: 0, week: week, page: requestedPage, localFilter: true, periods: chosen, term: term)
                    }.value
                }
                return try await Task.detached(priority: .userInitiated) {
                    let fetched = snapshot.page
                    return (fetched, fetched.roomRows, fetched.buildingOptions, snapshot.fetchedAt)
                }.value
            }
            guard !Task.isCancelled, requestIdentity == reloadKey else { return }
            fetchedAt = prepared.0.querySucceeded && !prepared.0.sections.isEmpty ? prepared.3 : nil
            if !prepared.2.isEmpty { savedBuildings = prepared.2 }
            cachedRows = prepared.1
            let fetched = prepared.0
            page = fetched
            buildingValue = FreeClassroom.selectedBuilding(in: savedBuildings,
                campus: campusValue, current: buildingValue)
        } catch is CancellationError {
            return
        } catch let error as FreeClassroomError {
            guard !Task.isCancelled, requestIdentity == reloadKey else { return }
            let needsLogin: Bool
            if case .needsLogin = error {
                needsLogin = true
            } else {
                needsLogin = false
            }
            fetchedAt = nil
            page = FreeClassroom.Page(note: error.errorDescription ?? "查询失败", needsLogin: needsLogin)
            message = needsLogin ? "" : page.note
        } catch {
            guard !Task.isCancelled, requestIdentity == reloadKey else { return }
            fetchedAt = nil
            page = FreeClassroom.Page()
            message = error.localizedDescription
        }
        loading = false
    }
}
