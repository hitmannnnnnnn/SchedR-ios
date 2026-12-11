import SwiftUI
import UIKit

struct ExpressPickupMatch: Identifiable {
    let platform: ExpressPlatform
    let parcel: ExpressParcel

    var id: String { platform.rawValue + "|" + parcel.id }
}

struct ExpressParcelRow: View {
    let item: ExpressParcel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !item.station.isEmpty { Text(item.station).font(.headline) }
            if !item.pickupCode.isEmpty {
                Text(item.pickupCode).font(.title2.bold()).textSelection(.enabled)
                    .accessibilityLabel("取件码 " + item.pickupCode)
            }
            if !item.summary.isEmpty { Text(item.summary).font(.subheadline) }
            if !item.status.isEmpty { Text(item.status).font(.caption).foregroundStyle(.secondary) }
            if !item.number.isEmpty { Text(item.number).font(.caption.monospaced()).textSelection(.enabled) }
        }
        .padding(.vertical, 6)
    }
}

struct ExpressTrackingView: View {
    let state: ExpressModel
    @State private var waybill: String
    @State private var carrier: ExpressCarrier?
    @State private var scanning = false
    @State private var scanError = ""
    @FocusState private var editing: Bool
    @Environment(\.openURL) private var openURL

    init(state: ExpressModel, initialWaybill: String = "", suggestedCarrier: ExpressCarrier? = nil) {
        self.state = state
        _waybill = State(initialValue: initialWaybill)
        _carrier = State(initialValue: suggestedCarrier)
    }

    private var normalized: String? { ExpressWaybill.normalized(waybill) }

    var body: some View {
        Form {
            Section("运单号") {
                TextField("输入或扫码填写运单号", text: $waybill)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .keyboardType(.asciiCapable)
                    .focused($editing)
                    .submitLabel(.done)
                    .onSubmit { editing = false }
                Button { editing = false; scanning = true } label: {
                    Label("扫面单条码", systemImage: "barcode.viewfinder")
                }
                if !scanError.isEmpty {
                    Text(scanError).font(.footnote).foregroundStyle(.red)
                } else if !waybill.isEmpty && normalized == nil {
                    Text("请输入有效的运单号（仅字母和数字）")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            if let normalized {
                Section("取件记录") {
                    let matches = state.matches(waybill: normalized)
                    if matches.isEmpty {
                        Text("已加载的包裹里没有这笔运单").foregroundStyle(.secondary)
                    }
                    ForEach(matches) { match in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(match.platform.title).font(.caption).foregroundStyle(.secondary)
                            ExpressParcelRow(item: match.parcel)
                        }
                    }
                    if state.connected && state.platform != .jd {
                        Button("刷新\(state.platform.shortTitle)包裹") {
                            Task { await state.refresh(parcelsOnly: true) }
                        }.disabled(state.busy)
                        if state.busy { ProgressView() }
                        if !state.parcelError.isEmpty {
                            Text(state.parcelError).font(.footnote).foregroundStyle(.red)
                        }
                    }
                }
            }

            Section {
                Picker("快递公司", selection: $carrier) {
                    Text("请选择").tag(nil as ExpressCarrier?)
                    ForEach(ExpressCarrier.allCases) { company in
                        Text(company.title).tag(Optional(company))
                    }
                }
                if let carrier {
                    Button {
                        editing = false
                        if let normalized { UIPasteboard.general.string = normalized }
                        openURL(carrier.trackingURL)
                    } label: {
                        Label(normalized == nil ? "打开官网查件" : "复制单号并打开官网", systemImage: "arrow.up.right.square")
                    }
                    .disabled(!waybill.isEmpty && normalized == nil)
                }
            } header: {
                Text("物流轨迹")
            } footer: {
                if carrier != nil && normalized != nil {
                    Text("在官网粘贴运单号并查询。")
                }
            }
        }
        .navigationTitle("查物流")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: waybill) { _, _ in scanError = "" }
        .sheet(isPresented: $scanning) {
            ScannerView { scanned in
                guard let number = ExpressWaybill.normalized(scanned) else {
                    scanError = "未识别到运单号，请扫面单上的条码"
                    return
                }
                waybill = number
                scanError = ""
            }
        }
    }
}
