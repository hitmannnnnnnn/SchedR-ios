import Foundation

/// 座位扫码签到：扫桌上的二维码，把参数拼到码里的 URL 上再打开网页。
///
/// ## 为什么是「打开网页」而不是调接口
///
/// 上游 `SeatScreen` 的做法就是：扫到含 `front/apps/seatengine/code` 的 URL 后，
/// 在后面拼 `&num=&reserveId=&room=&signType=`，再用 WebView 打开让服务端处理签到。
/// 签到这一步没有独立的 JSON 接口 —— 我照它做，不自创。
///
/// `signType`：1 = 签到，2 = 回座（暂离后回位）。
enum SeatCheckIn {

    /// 二维码里必须出现的路径片段（判断「这是不是座位码」）
    static let codePath = "front/apps/seatengine/code"

    static func isSeatCode(_ raw: String) -> Bool {
        raw.contains(codePath)
    }

    /// 把预约信息拼到扫到的 URL 上。
    ///
    /// - Parameters:
    ///   - seatNum: 座位号
    ///   - reserveID: 预约 id（我的预约里那条的 id）
    ///   - roomID: 房间 id
    ///   - signType: 1 签到 / 2 回座
    static func composeURL(
        scanned: String, seatNum: String, reserveID: String, roomID: String, signType: Int
    ) -> URL? {
        let text = scanned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSeatCode(text) else { return nil }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=?#+")
        func encode(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        let separator = text.contains("?") ? "&" : "?"
        let composed = text + separator
            + "num=" + encode(seatNum)
            + "&reserveId=" + encode(reserveID)
            + "&room=" + encode(roomID)
            + "&signType=" + String(signType)
        return URL(string: composed)
    }

    static func title(for signType: Int) -> String {
        signType == 2 ? "扫回座位" : "扫码签到"
    }
}
