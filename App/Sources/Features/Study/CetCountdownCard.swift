import SwiftUI

/// 四六级倒计时卡片。
///
/// 放在成绩页顶部：这一页本来就看学业，倒计时属于同一条动线上的信息。
/// 视觉克制——只在左侧用一条品牌色竖线，不做大色块。
///
/// 数据全部来自 `CetCountdown`（已知考期优先，超出后按规则兜底）。
/// 规则推算出来的场次会标注「待官方确认」，避免把一个估算值当成官方日期。
struct CetCountdownCard: View {
    @State private var result = CetCountdown.compute()

    private let ticker = Timer.publish(every: 3600, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(.tint)
                .frame(width: 3, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("四六级")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    if !result.isConfirmed {
                        Text("待官方确认")
                            .font(.system(size: 9))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if result.days > 1 {
                        Text(result.headline)
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Text("天")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(result.headline)
                            .font(.headline)
                    }
                }
            }

            Spacer(minLength: 0)

            Text(result.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 4)
        .onReceive(ticker) { _ in
            // 每小时重算一次：跨天时天数要跟着变
            result = CetCountdown.compute()
        }
    }
}
