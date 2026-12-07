import Foundation

/// 空闲教室查询。
///
/// 教务（金智 URP）没有公开文档，各校部署的路径、参数名、返回形态都不一样，
/// 网上能查到的写法只有单一来源、本机也无法验证（未登录时网关对 `/student/*` 一律 502）。
/// 所以这里不硬编码参数：Python 侧 `urp_bridge.fetch_free_classroom` 先读入口页，
/// 用页面自己给出的 action / 隐藏字段 / 教学楼下拉去提交，再把结果转成 JSON。
/// Swift 只负责三件事：解析、把失败原因原样抬到界面、保留原始响应供排障。
final class FreeClassroomRepository {

    struct Building: Identifiable, Equatable {
        let value: String
        let name: String
        var id: String { value.isEmpty ? name : value + "|" + name }

        var label: String { name.isEmpty ? value : name }
    }

    struct Row: Identifiable, Equatable {
        let room: String
        let building: String
        let cells: [String]
        var id: String { building + "|" + room }

        /// 与 Python 侧 `_classroom_free` 保持一致：空、空闲、短横线都算没课。
        var occupied: [Bool] { cells.map { !FreeClassroomRepository.isFree($0) } }
    }

    struct Page {
        var ok = false
        var columns: [String] = []
        var rows: [Row] = []
        var buildings: [Building] = []
        var buildingField = ""
        var note = ""
        /// true 表示教务会话失效，需要重新过验证码 —— 不能让界面显示成「没有教室」
        var needsLogin = false
        /// 排障用：接口每一步的状态码、长度、片段、实际提交的表单
        var diagnostics = ""

        var classroomCount: Int { rows.count }
    }

    enum ClassroomError: LocalizedError {
        case failed(String)

        var errorDescription: String? {
            if case .failed(let message) = self { return message }
            return nil
        }
    }

    private let bridge: PyBridge

    init(bridge: PyBridge = .shared) {
        self.bridge = bridge
    }

    // MARK: - 对外

    /// 只取教学楼清单（入口页下拉），给界面先填选择器。
    func buildings() -> Page {
        do {
            let raw = try bridge.call("urp_bridge", "classroom_buildings", [.string("")])
            return Self.parse(raw)
        } catch {
            return Self.failure(error)
        }
    }

    /// 查某个教学楼某一周的空闲教室。`building` 传下拉里的 value；`week` 传 0 表示用页面默认周。
    func fetch(building: String, week: Int) -> Page {
        do {
            let raw = try bridge.call(
                "urp_bridge", "fetch_free_classroom",
                [.string(""), .string(building), .int(week)]
            )
            return Self.parse(raw)
        } catch {
            return Self.failure(error)
        }
    }

    // MARK: - 解析（internal 供测试）

    static func parse(_ raw: String) -> Page {
        var page = Page()
        guard let root = jsonObject(raw) else {
            page.note = "空闲教室数据解析失败"
            return page
        }

        page.ok = bool(root["ok"])
        page.note = string(root["note"])
        page.buildingField = string(root["building_field"])

        for case let item as [String: Any] in (root["buildings"] as? [Any]) ?? [] {
            let value = string(item["value"])
            let name = string(item["name"])
            if value.isEmpty && name.isEmpty { continue }
            page.buildings.append(Building(value: value, name: name))
        }

        for case let item as [String: Any] in (root["rows"] as? [Any]) ?? [] {
            let room = string(item["room"])
            if room.isEmpty { continue }
            let cells = ((item["cells"] as? [Any]) ?? []).map { string($0) }
            page.rows.append(
                Row(room: room, building: string(item["building"]), cells: cells)
            )
        }

        page.columns = ((root["columns"] as? [Any]) ?? []).map { string($0) }

        var diag: [String: Any] = [:]
        if let tried = root["diag"] { diag["diag"] = tried }
        if let payload = root["payload"] { diag["payload"] = payload }
        if let index = root["index"] { diag["index"] = index }
        diag["ok"] = page.ok
        if !page.note.isEmpty { diag["note"] = page.note }
        page.diagnostics = diag.isEmpty ? "" : Self.pretty(diag)

        // 解析不出教室但 Python 说成功，属于「结构变了」，不能当成没有教室
        if page.ok && page.rows.isEmpty {
            page.note = "接口返回成功，但没有解析到教室行（可能返回结构与预期不同）"
        }
        return page
    }

    /// 单元格文本是不是「空闲」。与 Python 侧规则一致。
    static func isFree(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["", "空闲", "-", "—", "无", "空"].contains(value)
    }

    private static func failure(_ error: Error) -> Page {
        var page = Page()
        if let bridgeError = error as? PyBridgeError, bridgeError.isNeedCaptcha {
            page.needsLogin = true
            page.note = "需要重新登录教务系统"
            return page
        }
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            page.note = text
        } else {
            page.note = error.localizedDescription
        }
        return page
    }

    private static func jsonObject(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func string(_ any: Any?) -> String {
        if let text = any as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = any as? NSNumber { return number.stringValue }
        return ""
    }

    private static func bool(_ any: Any?) -> Bool {
        if let number = any as? NSNumber { return number.boolValue }
        if let text = any as? String { return text == "true" || text == "1" }
        return false
    }

    private static func pretty(_ object: [String: Any]) -> String {
        JSONText.encode(object)
    }
}

/// 把任意 JSON 对象压成一行文本（排障复制用）。
enum JSONText {
    static func encode(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.sortedKeys, .withoutEscapingSlashes]
              ),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }
}
