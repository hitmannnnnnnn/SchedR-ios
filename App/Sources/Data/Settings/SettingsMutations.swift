import Foundation

// MARK: - SettingsStore 的写入语义
//
// 对应 Kotlin `SettingsStore` 里两个有实际逻辑的 setter（其余都是简单赋值）。

extension SettingsStore {

    /// 写入学期起始日。
    func setTermStartEpochDay(_ value: Int64, term: TermSpec) {
        update { settings in
            settings.termStartEpochDay = value
            settings.termStartXnm = term.xnm
            settings.termStartTerm = term.term
        }
    }

    /// 写入「最近一次成功同步的学期」。
    ///
    /// 只在学期更新、或同学期但时间更晚时才覆盖 —— 否则用旧学期同步一次
    /// 会把这个标记退回去。
    func setLastSync(xnm: Int, term: Int, at: Int64) {
        update { settings in
            let previousRank = settings.lastXnm * 3 + settings.lastTerm
            let incomingRank = xnm * 3 + term
            let newerSemester = incomingRank > previousRank
            let sameSemesterLater = incomingRank == previousRank && at >= settings.lastSyncAt
            guard newerSemester || sameSemesterLater else { return }

            // 老数据兼容：termStart 已经写过，但 xnm/term 还没记（升级前只存了日期）
            if settings.termStartEpochDay > 0 && settings.termStartXnm == 0 && previousRank > 0 {
                settings.termStartXnm = settings.lastXnm
                settings.termStartTerm = settings.lastTerm
            }

            settings.lastXnm = xnm
            settings.lastTerm = term
            settings.lastSyncAt = at
        }
    }
}
