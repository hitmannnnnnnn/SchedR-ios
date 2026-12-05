import Foundation

/// 成绩 / 考试查询。
///
/// Python 侧 `urp_bridge.fetch_scores` / `fetch_exams` 返回的是页面抓取结果，
/// 统一包成 `{items:[...], note, fetched_at}`；会话失效时抛 `NEED_CAPTCHA`。
final class ScoreRepository {

    struct ScoresPage {
        var items: [ScoreItem] = []
        var note: String = ""
        var fetchedAt: Int64 = 0
        /// true 表示会话失效，需要重新过验证码 —— 不能让界面显示成「没有成绩」
        var needsLogin: Bool = false
    }

    struct ExamsPage {
        var items: [ExamItem] = []
        var note: String = ""
        var fetchedAt: Int64 = 0
        var needsLogin: Bool = false
    }

    enum ScoreError: LocalizedError {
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

    func fetchScores() -> Result<ScoresPage, ScoreError> {
        do {
            try bridge.start()
            let raw = try bridge.call("urp_bridge", "fetch_scores", [.string("")])
            return .success(Self.parseScores(raw))
        } catch {
            return Self.mapError(error) { ScoresPage(items: [], note: $0, needsLogin: true) }
        }
    }

    func fetchExams() -> Result<ExamsPage, ScoreError> {
        do {
            try bridge.start()
            let raw = try bridge.call("urp_bridge", "fetch_exams", [.string("")])
            return .success(Self.parseExams(raw))
        } catch {
            return Self.mapError(error) { ExamsPage(items: [], note: $0, needsLogin: true) }
        }
    }

    // MARK: - 解析（internal 供测试）

    static func parseScores(_ raw: String) -> ScoresPage {
        guard let root = jsonObject(raw) else {
            return ScoresPage(note: "成绩数据解析失败")
        }
        let items = (root["items"] as? [Any]) ?? []
        var parsed: [ScoreItem] = []
        parsed.reserveCapacity(items.count)

        for case let item as [String: Any] in items {
            let course = string(item["course"])
            if course.isEmpty { continue }
            parsed.append(
                ScoreItem(
                    course: course,
                    score: string(item["score"]),
                    credit: string(item["credit"]),
                    gpa: string(item["gpa"]),
                    nature: string(item["nature"]),
                    teacher: string(item["teacher"]),
                    term: string(item["term"]),
                    code: string(item["code"])
                )
            )
        }

        return ScoresPage(
            items: parsed,
            note: string(root["note"]),
            fetchedAt: Int64(number(root["fetched_at"]) ?? 0)
        )
    }

    static func parseExams(_ raw: String) -> ExamsPage {
        guard let root = jsonObject(raw) else {
            return ExamsPage(note: "考试数据解析失败")
        }
        let items = (root["items"] as? [Any]) ?? []
        var parsed: [ExamItem] = []
        parsed.reserveCapacity(items.count)

        for case let item as [String: Any] in items {
            let course = string(item["course"])
            if course.isEmpty { continue }
            parsed.append(
                ExamItem(
                    course: course,
                    timeText: string(item["time_text"]),
                    place: string(item["place"]),
                    seat: string(item["seat"]),
                    name: string(item["name"]),
                    teacher: string(item["teacher"]),
                    startAt: Int64(number(item["start_at"]) ?? 0)
                )
            )
        }

        return ExamsPage(
            items: parsed,
            note: string(root["note"]),
            fetchedAt: Int64(number(root["fetched_at"]) ?? 0)
        )
    }

    // MARK: - 私有

    /// 会话失效（NEED_CAPTCHA）不算错误，转成 `needsLogin` 让界面提示重新登录。
    private static func mapError<T>(
        _ error: Error, needsLogin make: (String) -> T
    ) -> Result<T, ScoreError> {
        if let bridgeError = error as? PyBridgeError, bridgeError.isNeedCaptcha {
            return .success(make("需要重新登录教务系统"))
        }
        let message: String
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            message = text
        } else {
            message = error.localizedDescription
        }
        return .failure(.failed(message))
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

    private static func number(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text) }
        return nil
    }
}
