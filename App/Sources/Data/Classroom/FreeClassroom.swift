import Foundation

/// 空闲教室的数据模型与仓库。
///
/// 教务（金智 URP）的真实页面是 `/student/teachingResources/freeClassroom/today`，
/// 表格两列：「节次 | 空闲教室」，单元格里是一串 `C419 (84),C417 (84)`。
/// 也就是说服务端直接给的是**空闲**教室，界面不需要再做「占用/空闲」的猜测。
enum FreeClassroom {

    /// 一个教室 + 它的座位数
    struct Entry: Identifiable, Hashable, Codable {
        let room: String
        let capacity: Int
        var building: String = ""
        var buildingName: String = ""
        var campus: String = ""
        var number: String = ""

        var id: String { building.isEmpty ? room : building + "|" + (number.isEmpty ? room + "|" + String(capacity) : number) }

        var capacityText: String { capacity > 0 ? "\(capacity) 座" : "" }
    }

    /// 一个节次下所有空闲教室
    struct Section: Identifiable, Hashable, Codable {
        let period: Int
        let label: String
        let time: String
        let rooms: [Entry]

        var id: Int { period }

        var title: String { time.isEmpty ? label : "\(label)  \(time)" }
    }

    /// 教学楼（右侧竖排）
    struct Building: Identifiable, Hashable, Codable {
        let name: String
        let value: String
        var campus: String = ""

        var id: String { value }
        // 用户自定义分类，不是教务教学楼编号，不参与网络请求。
        var isSportsCategory: Bool { value.hasSuffix("|~sports") }
    }

    /// 把「节次 → 教室」翻过来：某间教室这一天哪几节空着
    struct RoomRow: Identifiable, Hashable {
        let room: String
        let capacity: Int
        let periods: Set<Int>
        var building: String = ""
        var buildingName: String = ""
        var campus: String = ""
        var number: String = ""

        var id: String { building.isEmpty ? room : building + "|" + (number.isEmpty ? room + "|" + String(capacity) : number) }

        /// 1…10 节，每节一个状态，界面按顺序画格子
        func isFree(_ period: Int) -> Bool { periods.contains(period) }
    }

    struct Page: Equatable, Codable {
        var querySucceeded: Bool = false
        var sections: [Section] = []
        var buildings: [Building] = []
        /// 教务页面自己高亮的那栋楼。参数被忽略时它会和用户选的不一样，
        /// 界面必须照实说，不能让用户以为选的那栋生效了。
        var currentBuilding: String = ""
        var note: String = ""
        var needsLogin: Bool = false
        var diagnostics: String = ""
        /// 这一条响应里到底有什么（页面多大、几个表格、几处「第N节」），
        /// 解析失败时要能一眼看出是「数据没下发」还是「我解析错了」。
        var metrics: String = ""
        var pageNumber: Int = 1
        var pageSize: Int = 0
        var totalCount: Int = 0

        var isEmpty: Bool { sections.isEmpty }

        var totalRooms: Int { roomRows.count }

        var buildingOptions: [Building] {
            var options = Dictionary(buildings.map { ($0.value, $0) }, uniquingKeysWith: { first, _ in first })
            for section in sections {
                for entry in section.rooms where !entry.building.isEmpty {
                    options[entry.building] = Building(name: entry.buildingName, value: entry.building,
                                                       campus: entry.campus)
                }
            }
            return options.values.sorted { left, right in
                if left.campus != right.campus { return left.campus < right.campus }
                if left.isSportsCategory != right.isSportsCategory { return !left.isSportsCategory }
                return FreeClassroom.naturalLess(left.value.components(separatedBy: "|").last ?? left.value,
                                                 right.value.components(separatedBy: "|").last ?? right.value)
            }
        }

        /// 按用户要求将未确认记录归入“体育场”，只改变展示分类，保留原始快照。
        func groupingUnconfirmedRooms() -> Page {
            var displayed = self
            displayed.sections = sections.map { section in
                let rooms = section.rooms.map { entry -> Entry in
                    guard entry.building.isEmpty, entry.buildingName.hasSuffix("归属待确认") else { return entry }
                    var grouped = entry
                    grouped.building = entry.campus + "|~sports"
                    grouped.buildingName = "体育场"
                    return grouped
                }
                return Section(period: section.period, label: section.label, time: section.time, rooms: rooms)
            }
            let campuses = Set(buildings.map(\.campus) + sections.flatMap { $0.rooms.map(\.campus) })
            for campus in campuses.sorted() where campus == "01" || campus == "02" {
                let value = campus + "|~sports"
                if !displayed.buildings.contains(where: { $0.value == value }) {
                    displayed.buildings.append(Building(name: "体育场", value: value, campus: campus))
                }
            }
            return displayed
        }

        /// 按教室汇总，节次升序、教室按自然顺序（C2 < C10）
        var roomRows: [RoomRow] {
            var order: [String] = []
            var capacity: [String: Int] = [:]
            var periods: [String: Set<Int>] = [:]
            var entries: [String: Entry] = [:]
            for section in sections {
                for entry in section.rooms {
                    let key = entry.id
                    entries[key] = entry
                    if periods[key] == nil {
                        order.append(key)
                        periods[key] = []
                        capacity[key] = entry.capacity
                    }
                    periods[key, default: []].insert(section.period)
                    if entry.capacity > 0 {
                        capacity[key] = entry.capacity
                    }
                }
            }
            return order
                .compactMap { key -> RoomRow? in
                    guard let entry = entries[key] else { return nil }
                    return RoomRow(room: entry.room, capacity: capacity[key] ?? 0,
                                   periods: periods[key] ?? [], building: entry.building,
                                   buildingName: entry.buildingName, campus: entry.campus, number: entry.number)
                }
                .sorted { FreeClassroom.naturalLess($0.number.isEmpty ? $0.room : $0.number,
                                                  $1.number.isEmpty ? $1.room : $1.number) }
        }

        /// 所有出现过的节次（升序），界面画表头用
        var periods: [Int] {
            Array(Set(sections.map(\.period))).sorted()
        }
    }

    /// 无“不限”选项；目录加载后选择当前校区编号最小的楼栋。
    static func selectedBuilding(in options: [Building], campus: String, current: String) -> String {
        let scoped = options.filter { $0.campus == campus }
        if scoped.contains(where: { $0.value == current }) { return current }
        return scoped.sorted {
            if $0.isSportsCategory != $1.isSportsCategory { return !$0.isSportsCategory }
            return naturalLess($0.value, $1.value)
        }.first?.value ?? ""
    }

    /// 多选节次要求全部空闲；空选择保留当天全部结果，不推断缺失节次。
    static func matchingRows(_ rows: [RoomRow], periods: Set<Int>) -> [RoomRow] {
        rows.filter { periods.isSubset(of: $0.periods) }
    }

    static let periodLabels = ["第一节", "第二节", "第三节", "第四节", "第五节",
                               "第六节", "第七节", "第八节", "第九节", "第十节"]

    /// 教室号的自然顺序：先比字母前缀，再比数字（避免 C10 排在 C2 前面）
    static func naturalLess(_ lhs: String, _ rhs: String) -> Bool {
        let result = lhs.compare(rhs, options: [.numeric, .caseInsensitive],
                                 locale: Locale(identifier: "en_US_POSIX"))
        return result == .orderedSame ? lhs < rhs : result == .orderedAscending
    }
}

enum FreeClassroomError: LocalizedError {
    case failed(String)
    case needsLogin(String)

    var errorDescription: String? {
        switch self {
        case .failed(let text): return text
        case .needsLogin(let text): return text
        }
    }
}

final class FreeClassroomRepository {

    private let bridge: PyBridge

    init(bridge: PyBridge = .shared) {
        self.bridge = bridge
    }

    /// 查某教学楼某一天的空闲教室；`building` 传空表示教务默认的那栋
    func fetch(building: String, date: String, period: Int = 0, week: Int = 0,
               page: Int = 1, localFilter: Bool = false, periods: String = "", term: String = "", fullDay: Bool = false) throws -> FreeClassroom.Page {
        try bridge.start()
        let args: [ScheduleRepository.PythonArgument] = [
            .string(""), .string(building), .string(date), .int(period), .int(week), .int(page), .bool(localFilter), .string(periods), .string(term), .bool(fullDay)
        ]
        let raw: String
        do {
            raw = try bridge.call("urp_bridge", "fetch_free_classroom_json", args)
        } catch {
            throw Self.failure(error)
        }
        return try Self.parse(raw)
    }

    /// 只取教学楼清单（页面右侧竖排）
    func buildings() throws -> [FreeClassroom.Building] {
        try bridge.start()
        let raw: String
        do {
            raw = try bridge.call("urp_bridge", "classroom_buildings", [.string("")])
        } catch {
            throw Self.failure(error)
        }
        return try Self.parse(raw).buildings
    }

    private static func failure(_ error: Error) -> FreeClassroomError {
        if let bridgeError = error as? PyBridgeError, bridgeError.isNeedCaptcha {
            return .needsLogin("教务会话已过期（登录页被重定向回来了）")
        }
        return .failed(error.localizedDescription)
    }

    // MARK: - JSON

    static func parse(_ raw: String) throws -> FreeClassroom.Page {
        guard let data = raw.data(using: .utf8), !data.isEmpty else {
            throw FreeClassroomError.failed("教务返回了空内容")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FreeClassroomError.failed("教务返回的不是 JSON")
        }

        var page = FreeClassroom.Page()
        let ok = (object["ok"] as? Bool) ?? false
        page.querySucceeded = ok
        page.note = string(object["note"])
        page.currentBuilding = string(object["current"])
        page.pageNumber = (object["page"] as? Int) ?? 1
        page.pageSize = int(object["page_size"])
        page.totalCount = int(object["total_count"])

        if let list = object["buildings"] as? [[String: Any]] {
            page.buildings = list.compactMap { item in
                let name = string(item["name"])
                guard !name.isEmpty else { return nil }
                let value = string(item["value"])
                return FreeClassroom.Building(name: name, value: value.isEmpty ? name : value,
                                               campus: string(item["campus"]))
            }
        }

        if let list = object["sections"] as? [[String: Any]] {
            page.sections = list.compactMap { item in
                let period = int(item["period"])
                guard period > 0 else { return nil }
                let rooms = (item["rooms"] as? [[String: Any]] ?? []).compactMap { raw -> FreeClassroom.Entry? in
                    let room = string(raw["room"])
                    guard !room.isEmpty else { return nil }
                    return FreeClassroom.Entry(room: room, capacity: int(raw["capacity"]),
                        building: string(raw["building"]), buildingName: string(raw["building_name"]),
                        campus: string(raw["campus"]), number: string(raw["room_number"]))
                }
                return FreeClassroom.Section(
                    period: period,
                    label: string(item["label"]).isEmpty ? "第\(period)节" : string(item["label"]),
                    time: string(item["time"]),
                    rooms: rooms.sorted { FreeClassroom.naturalLess($0.number.isEmpty ? $0.room : $0.number,
                                                                    $1.number.isEmpty ? $1.room : $1.number) }
                )
            }
        }

        if !ok {
            page.needsLogin = page.note.contains("NEED_CAPTCHA")
                || page.note.contains("重新登录")
                || page.note.contains("登录")
        }

        // 失败时把整份响应留下来，用户一粘就能定位；成功时只留尝试记录，避免界面太吵
        page.diagnostics = ok ? brief(object) : raw
        page.metrics = metricsLine(object["diag"])
        if ok && page.sections.isEmpty && page.note.isEmpty {
            page.note = "接口返回成功，但这一天没有空闲教室（可能整栋楼都有课）"
        }
        return page
    }

    /// 把 diag.metrics 说成人话
    static func metricsLine(_ diag: Any?) -> String {
        guard let diag = diag as? [String: Any],
              let metrics = diag["metrics"] as? [String: Any] else { return "" }
        let html = int(metrics["html_len"])
        let size = html >= 1024 * 1024
            ? String(format: "%.1f MB", Double(html) / 1024 / 1024)
            : String(format: "%.0f KB", Double(html) / 1024)
        var parts = ["页面 \(size)"]
        parts.append("表格 \(int(metrics["tables"])) 个")
        if let iframes = metrics["iframes"] as? [Any], !iframes.isEmpty {
            parts.append("iframe \(iframes.count) 个")
        }
        parts.append("「第N节」\(int(metrics["section_hits"])) 处")
        parts.append("「教室(容量)」\(int(metrics["room_hits"])) 处")
        if let used = diag["iframe_used"] as? String, !used.isEmpty {
            parts.append("已用 iframe")
        }
        return parts.joined(separator: " · ")
    }

    private static func brief(_ object: [String: Any]) -> String {
        guard let payload = object["payload"] as? [String: Any], !payload.isEmpty else { return "" }
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return "查询参数：\(text)"
        }
        return ""
    }

    private static func string(_ value: Any?) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    private static func int(_ value: Any?) -> Int {
        switch value {
        case let number as NSNumber: return number.intValue
        case let text as String: return Int(text) ?? 0
        default: return 0
        }
    }
}
