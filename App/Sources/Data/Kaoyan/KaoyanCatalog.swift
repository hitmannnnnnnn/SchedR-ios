import Foundation

/// 考研择校数据（内置资产，离线可用）。
///
/// 数据边界（必须写清楚，避免以后误以为有分数线）：
///  · 招生单位 936 所 —— 来自研招网院校库，可用字段：地区、主管部门、双一流、自划线、研究生院；
///    **没有**复试线、国家线、招生人数；
///  · 408 专业目录 1671 条 —— 可用字段：院校、学院、专业代码/名称、学位类型、地区、拟招生人数；
///    **没有**复试线、报录比。
///
/// 所以择校只用客观可核对的维度做对比，不臆造任何分数线。
struct KaoyanSchool: Hashable, Identifiable {
    var name: String = ""
    var region: String = ""
    /// 主管部门，如「教育部」「天津市」
    var department: String = ""
    var doubleFirstClass: Bool = false
    /// 34 所自划线院校
    var selfMarking: Bool = false
    var hasGraduateSchool: Bool = false

    var id: String { name }
}

struct KaoyanOffering: Hashable, Identifiable {
    var school: String = ""
    var college: String = ""
    var majorCode: String = ""
    var majorName: String = ""
    /// 学术学位 / 专业学位
    var degreeType: String = ""
    var region: String = ""
    /// 2026 拟招生人数（可能是空串）
    var enrollment: String = ""
    /// 原始招生说明，如「专业：56(不含推免)」
    var planned: String = ""

    var id: String { "\(school)|\(majorCode)|\(college)|\(majorName)" }

    var enrollmentCount: Int { Int(enrollment) ?? 0 }
}

/// 择校查询。纯数据结构 + 纯函数，便于离线单测。
struct KaoyanCatalog {
    var schools: [KaoyanSchool] = []
    var offerings: [KaoyanOffering] = []

    /// 按关键词筛专业：校名 / 专业名 / 专业代码 / 地区 / 学院都能命中。
    ///
    /// 排序规则（决定「好不好考」的第一印象）：
    ///   自划线 > 双一流 > 有研究生院 > 招生人数多的 > 校名
    /// 这是「难易/平台」的粗略代理，不是录取概率。
    func search(_ keyword: String, onlyDoubleFirst: Bool = false) -> [KaoyanOffering] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates = offerings

        if onlyDoubleFirst {
            let names = Set(schools.filter(\.doubleFirstClass).map(\.name))
            candidates = candidates.filter { names.contains($0.school) }
        }

        if !kw.isEmpty {
            candidates = candidates.filter { item in
                item.school.localizedCaseInsensitiveContains(kw)
                    || item.majorName.localizedCaseInsensitiveContains(kw)
                    || item.majorCode.contains(kw)
                    || item.region.localizedCaseInsensitiveContains(kw)
                    || item.college.localizedCaseInsensitiveContains(kw)
            }
        }

        let index = Dictionary(uniqueKeysWithValues: schools.map { ($0.name, $0) })
        return candidates.sorted { a, b in
            let sa = index[a.school], sb = index[b.school]

            let selfA = sa?.selfMarking ?? false, selfB = sb?.selfMarking ?? false
            if selfA != selfB { return selfA }

            let doubleA = sa?.doubleFirstClass ?? false, doubleB = sb?.doubleFirstClass ?? false
            if doubleA != doubleB { return doubleA }

            let gradA = sa?.hasGraduateSchool ?? false, gradB = sb?.hasGraduateSchool ?? false
            if gradA != gradB { return gradA }

            if a.enrollmentCount != b.enrollmentCount {
                return a.enrollmentCount > b.enrollmentCount
            }
            return a.school < b.school
        }
    }

    /// 院校维度搜索（只看学校本身）。
    func searchSchools(_ keyword: String, onlyDoubleFirst: Bool = false) -> [KaoyanSchool] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates = schools

        if onlyDoubleFirst {
            candidates = candidates.filter(\.doubleFirstClass)
        }
        if !kw.isEmpty {
            candidates = candidates.filter {
                $0.name.localizedCaseInsensitiveContains(kw)
                    || $0.region.localizedCaseInsensitiveContains(kw)
            }
        }

        return candidates.sorted { a, b in
            if a.selfMarking != b.selfMarking { return a.selfMarking }
            if a.doubleFirstClass != b.doubleFirstClass { return a.doubleFirstClass }
            if a.hasGraduateSchool != b.hasGraduateSchool { return a.hasGraduateSchool }
            return a.name < b.name
        }
    }

    func schoolInfo(_ name: String) -> KaoyanSchool? {
        schools.first { $0.name == name }
    }
}
