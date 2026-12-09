import Foundation

/// 2026-12-09 官方 room/info 响应及 seat_select.js：三位编号、全天预约区间、停用座位。
struct SeatDayPlan {
    struct Interval { let start: Double; let end: Double }
    let day: String
    let numbers: [String]
    let disabled: Set<String>
    let reserves: [String: [Interval]]
    let slots: [(start: String, end: String)]
    let serverNow: Date

    static func key(_ number: String) -> String? {
        guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(number), value > 0 else { return nil }
        return String(value)
    }

    static func timestamp(day: String, time: String) -> Double? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.isLenient = false
        let text = day + " " + time
        guard let date = formatter.date(from: text), formatter.string(from: date) == text else { return nil }
        return date.timeIntervalSince1970 * 1000
    }

    func occupied(start: String, end: String) throws -> Set<String> {
        guard let from = Self.timestamp(day: day, time: start),
              let to = Self.timestamp(day: day, time: end), from < to,
              let first = slots.firstIndex(where: { $0.start == start }),
              let last = slots.firstIndex(where: { $0.end == end }), first <= last,
              (first..<last).allSatisfy({ slots[$0].end == slots[$0 + 1].start }) else {
            throw SeatAPI.SeatError.badPayload("请选择有效的起始时间和结束时间")
        }
        var result = disabled
        for (number, periods) in reserves where periods.contains(where: { $0.start < to && $0.end > from }) {
            result.insert(number)
        }
        return result
    }

    func availableSlots(now: Date = Date()) -> [(start: String, end: String)] {
        let cutoff = max(now, serverNow).timeIntervalSince1970 * 1000
        return slots.filter { (Self.timestamp(day: day, time: $0.start) ?? 0) >= cutoff }
    }

    static func parse(_ data: Data, roomID: String, day: String) throws -> SeatDayPlan {
        func invalid(_ detail: String) -> SeatAPI.SeatError { .badPayload("占用数据不可识别：" + detail) }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw invalid("不是 JSON") }
        guard root["success"] as? Bool == true else {
            let message = root["msg"] as? String ?? root["message"] as? String ?? "服务端未确认成功"
            if message.contains("登录") { throw SeatAPI.SeatError.notLoggedIn }
            throw SeatAPI.SeatError.message(message)
        }
        guard let payload = root["data"] as? [String: Any],
              let room = payload["seatRoom"] as? [String: Any],
              let id = room["id"] as? NSNumber, id.stringValue == roomID,
              let capacity = room["capacity"] as? Int, (1...999).contains(capacity),
              let first = room["startSeatNum"] as? Int, first > 0, first + capacity - 1 <= 999,
              let isOpen = room["isOpen"] as? Int,
              room["picSeatMode"] as? Int == 1,
              let config = payload["seatConfig"] as? [String: Any], config["timeType"] as? Int == 0,
              let unit = config["timeUnit"] as? Int, (1...1440).contains(unit),
              let now = payload["serverNow"] as? Double, now > 0,
              let grouped = payload["groupedReservesMap"] as? [String: Any],
              let attributes = payload["seatAttributes"] as? [[String: Any]],
              let special = room["seatEngineSpecialTime"] as? [String: Any],
              SeatAPI.isoWeekdayIndex(day) != nil else { throw invalid("缺少房间、编号、时段或预约明细") }
        let weekday = SeatAPI.weekdayKey(for: day)
        guard let open = special[weekday + "StartTime"] as? String,
              let close = special[weekday + "EndTime"] as? String,
              timestamp(day: day, time: open) != nil, timestamp(day: day, time: close) != nil,
              let pauses = special[weekday + "PauseTimes"] as? [[String: Any]],
              let common = payload["commonPauseTimes"] as? [[String: Any]] else { throw invalid("缺少开放时间") }
        var blocked: [(String, String)] = []
        for item in pauses + common {
            guard let start = item["startTime"] as? String, let end = item["endTime"] as? String,
                  timestamp(day: day, time: start) != nil, timestamp(day: day, time: end) != nil,
                  start < end else { throw invalid("暂停时间格式错误") }
            blocked.append((start, end))
        }
        let slots = isOpen == 0 ? SeatBooking.timeSlots(open: open, close: close, step: unit).filter { slot in
            !blocked.contains { $0.0 < slot.end && $0.1 > slot.start }
        } : []
        let numbers = (first..<(first + capacity)).map { String(format: "%03d", $0) }
        var reserves: [String: [Interval]] = [:]
        for (number, value) in grouped {
            guard let key = key(number), let rows = value as? [[String: Any]] else { throw invalid("预约座位号格式错误") }
            for row in rows {
                guard let start = row["startTime"] as? Double, let end = row["endTime"] as? Double,
                      start > 0, start < end else { throw invalid("预约时间格式错误") }
                reserves[key, default: []].append(Interval(start: start, end: end))
            }
        }
        var disabled = Set<String>()
        for item in attributes {
            guard let number = item["seatNum"] as? String, let key = key(number),
                  let allowed = item["isReserve"] as? Int, [0, 1].contains(allowed) else { throw invalid("停用座位格式错误") }
            if allowed == 0 { disabled.insert(key) }
        }
        return SeatDayPlan(day: day, numbers: numbers, disabled: disabled, reserves: reserves,
                           slots: slots, serverNow: Date(timeIntervalSince1970: now / 1000))
    }
}
