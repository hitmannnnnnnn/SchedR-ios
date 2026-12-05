import Foundation

/// 好友。
///
/// ★ 为什么要存对方密码
///   没有服务器，好友的课表只能靠「用对方的教务账号登录一次」抓回来。
///   密码用 `Crypto` 加密后落盘，和「我的」账号同一套。
///
/// ★ 好友码是本地标识，不携带课表
///   没有后端让两台手机交换数据，好友码只用来「互相认人」，
///   真正拿到课表仍然需要对方的教务账号。
struct Friend: Codable, Equatable, Identifiable {
    var id: String
    /// 对方告诉我的好友码，纯展示用，可空
    var code: String = ""
    var nickname: String = ""
    var baseUrl: String = ""
    var account: String = ""
    /// Crypto 加密后的密文；空表示没记密码
    var passwordEnc: String = ""
    var cachedAt: Int64 = 0
    var xnm: Int = 0
    var term: Int = 1
    var student: StudentInfo = StudentInfo()
    var courses: [CourseBlock] = []
    /// 对方学校的作息；空表示还没抓到，渲染时回落到我自己的
    var periodTimes: [PeriodTime] = []

    var hasSchedule: Bool { !courses.isEmpty }

    func toSchedule() -> CachedSchedule {
        CachedSchedule(
            xnm: xnm, term: term, fetchedAt: cachedAt,
            student: student, courses: courses
        )
    }

    init(
        id: String, code: String = "", nickname: String = "", baseUrl: String = "",
        account: String = "", passwordEnc: String = "", cachedAt: Int64 = 0,
        xnm: Int = 0, term: Int = 1, student: StudentInfo = StudentInfo(),
        courses: [CourseBlock] = [], periodTimes: [PeriodTime] = []
    ) {
        self.id = id
        self.code = code
        self.nickname = nickname
        self.baseUrl = baseUrl
        self.account = account
        self.passwordEnc = passwordEnc
        self.cachedAt = cachedAt
        self.xnm = xnm
        self.term = term
        self.student = student
        self.courses = courses
        self.periodTimes = periodTimes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        nickname = try container.decodeIfPresent(String.self, forKey: .nickname) ?? ""
        baseUrl = try container.decodeIfPresent(String.self, forKey: .baseUrl) ?? ""
        account = try container.decodeIfPresent(String.self, forKey: .account) ?? ""
        passwordEnc = try container.decodeIfPresent(String.self, forKey: .passwordEnc) ?? ""
        cachedAt = try container.decodeIfPresent(Int64.self, forKey: .cachedAt) ?? 0
        xnm = try container.decodeIfPresent(Int.self, forKey: .xnm) ?? 0
        term = try container.decodeIfPresent(Int.self, forKey: .term) ?? 1
        student = try container.decodeIfPresent(StudentInfo.self, forKey: .student) ?? StudentInfo()
        courses = try container.decodeIfPresent([CourseBlock].self, forKey: .courses) ?? []
        periodTimes = try container.decodeIfPresent([PeriodTime].self, forKey: .periodTimes) ?? []
    }
}

/// 好友列表的本地存储，以及「我的好友码」。
final class FriendsStore {
    private let file: URL
    private let codeFile: URL
    private let lock = NSLock()

    /// 去掉了 0/O/1/I/L 这类容易看错的字符，报给对方时不会念错
    static let alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
    static let codeLength = 6

    init(directory: URL = AppPaths.container) {
        file = directory.appendingPathComponent("friends.json")
        codeFile = directory.appendingPathComponent("friend_code.txt")
    }

    func list() -> [Friend] {
        lock.lock()
        defer { lock.unlock() }
        return JsonFileStore.read([Friend].self, from: file) ?? []
    }

    func save(_ friends: [Friend]) {
        lock.lock()
        defer { lock.unlock() }
        JsonFileStore.write(friends, to: file)
    }

    func upsert(_ friend: Friend) {
        var current = list()
        if let index = current.firstIndex(where: { $0.id == friend.id }) {
            current[index] = friend
        } else {
            current.append(friend)
        }
        save(current)
    }

    func remove(id: String) {
        save(list().filter { $0.id != id })
    }

    func rename(id: String, nickname: String) {
        save(list().map { friend in
            var copy = friend
            if copy.id == id { copy.nickname = nickname }
            return copy
        })
    }

    /// 本机好友码：首次生成后固定下来。
    func myCode() -> String {
        lock.lock()
        defer { lock.unlock() }

        if let existing = try? String(contentsOf: codeFile, encoding: .utf8) {
            let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 4 { return trimmed }
        }

        let code = Self.makeCode()
        try? Data(code.utf8).write(to: codeFile, options: .atomic)
        return code
    }

    /// 生成一个好友码。抽出来单独放，测试可以验证字符集。
    static func makeCode(length: Int = codeLength) -> String {
        var result = ""
        let characters = Array(alphabet)
        for _ in 0..<length {
            result.append(characters[Int.random(in: 0..<characters.count)])
        }
        return result
    }
}
