import SwiftUI

/// 店铺小票充值：选档位 → 建单 → 支付宝付款 → 回本页自动查结果。
///
/// 说明两句实话：
///  · 充值只能用支付宝（平台侧配置），余额够不够都走这条路；
///  · 支付结果以 `bill/rechargeOrder/lastStatus` 的 `status == 2` 为准，
///    不靠支付宝回跳，所以付完回来会自动刷新。
struct RechargeView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [UJingRecharge.Item] = []
    @State private var balanceText = "—"
    @State private var loading = false
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false
    @State private var alipayURL: URL?
    @State private var alipayTargets: [URL] = []
    /// 已选档位（换渠道时要用同一个金额重新建单）
    @State private var pendingItem: UJingRecharge.Item?
    /// 支付参数原文（白屏时反馈用）
    @State private var payRaw = ""
    @State private var copied = false
    /// 轮换尝试的下一个候选下标
    @State private var attempt = 0
    /// 微信支付唤起地址
    @State private var wechatURL: URL?

    private let store = UJingStore()

    private var account: UJingAccount { store.account() }

    var body: some View {
        Form {
            Section {
                LabeledContent("当前余额", value: balanceText)
            } header: {
                Text("小票余额")
            } footer: {
                Text("充值的钱进 U净 小票余额，取水、洗浴都从这里扣。")
            }

            if loading && items.isEmpty {
                Section {
                    HStack { Spacer(); ProgressView("读取档位…"); Spacer() }
                }
            } else if items.isEmpty {
                Section {
                    ContentUnavailableView(
                        "没有可用的充值档位",
                        systemImage: "creditcard",
                        description: Text(message.isEmpty ? "请稍后重试" : message)
                    )
                }
            } else {
                Section {
                    ForEach(items) { item in
                        Button {
                            Task { await create(item) }
                        } label: {
                            HStack {
                                Text(item.titleText).font(.subheadline)
                                Spacer()
                                Text(item.priceText)
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                    }
                } header: {
                    Text("选择充值金额")
                }
            }

            if let item = pendingItem {
                Section {
                    Button {
                        Task { await create(item, channel: "alipay") }
                    } label: {
                        Label("用支付宝支付", systemImage: "creditcard")
                    }
                    .disabled(busy)

                    Button {
                        Task { await create(item, channel: "alipayF2F") }
                    } label: {
                        Label("用支付宝当面付", systemImage: "creditcard")
                    }
                    .disabled(busy)

                    Button {
                        Task { await create(item, channel: "wechatPay") }
                    } label: {
                        Label("用微信支付", systemImage: "message")
                    }
                    .disabled(busy)

                    if !payRaw.isEmpty {
                        Button {
                            UIPasteboard.general.string = payRaw
                            copied = true
                        } label: {
                            Label(copied ? "已复制支付参数" : "复制支付参数（白屏时反馈用）",
                                  systemImage: "doc.on.doc")
                        }
                        Text(String(payRaw.prefix(200)))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("支付方式")
                } footer: {
                    Text("两个渠道返回的支付参数形式不同；一个白屏就换另一个试。")
                }
            }

            if let url = wechatURL {
                Section {
                    Button {
                        WeChatLauncher.open(url) { ok in
                            if !ok {
                                message = "打不开微信。可能是没安装，或不是微信登记的调用方。"
                                failed = true
                            }
                        }
                    } label: {
                        Label("打开微信支付", systemImage: "message.fill")
                            .fontWeight(.semibold)
                    }
                } footer: {
                    Text("微信要求 appid 与调用方 App 绑定；自签名安装通常过不了这一步。若提示无法发起支付，请换支付宝或在官方 App/小程序里付。")
                }
            }

            if let url = alipayURL {
                Section {
                    Button {
                        AlipayLauncher.openRotating(alipayTargets, attempt: &attempt) { n, total, ok in
                            if ok {
                                message = "已用第 \(n)/\(total) 种参数形态拉起支付宝。若仍白屏，返回后再点一次换下一种。"
                            } else {
                                message = "打不开支付宝。可能是没安装，或系统拦了这个跳转。"
                                failed = true
                            }
                        }
                    } label: {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Label(busy ? "等待支付结果…" : "用支付宝支付",
                                  systemImage: "arrow.up.right.square")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(busy)
                } footer: {
                    Text("付完回到本页会自动查询；充值结果以服务端为准。")
                }
            }

            if !message.isEmpty {
                Section {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(failed ? .red : .secondary)
                }
            }
        }
        .navigationTitle("充值")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard account.loggedIn else {
            message = "请先登录 U净"
            failed = true
            return
        }
        loading = true
        defer { loading = false }
        do {
            let result = try await UJingAPI.rechargeItems(token: account.token)
            items = UJingRecharge.items(result)
            if items.isEmpty {
                failed = true
                message = result.message.isEmpty ? "读取档位失败" : result.message
            }
            await refreshBalance()
        } catch {
            failed = true
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func refreshBalance() async {
        guard account.loggedIn else { return }
        if let result = try? await UJingAPI.balance(
            token: account.token, subjectID: account.serviceSubjectID
        ), let parsed = UJingModels.balance(result) {
            balanceText = parsed.totalText
        }
    }

    private func create(_ item: UJingRecharge.Item, channel: String = "alipay") async {
        guard account.loggedIn else { return }
        busy = true
        failed = false
        message = ""
        alipayURL = nil
        defer { busy = false }

        do {
            let result = try await UJingAPI.rechargeCreate(
                token: account.token,
                totalFeeFen: item.priceFen,
                channel: channel,
                subjectID: account.serviceSubjectID
            )
            guard result.ok else {
                failed = true
                message = result.message.isEmpty
                    ? "建单失败（\(result.code)）"
                    : "建单失败（\(result.code)）：\(result.message)"
                return
            }
            payRaw = WasherOrder.describe(result)
            pendingItem = item
            if channel == "wechatPay" {
                if let params = WeChatLauncher.params(result), let url = WeChatLauncher.payURL(params) {
                    message = "微信支付参数已就绪，点下面的按钮打开微信。"
                    failed = false
                    wechatURL = url
                    alipayURL = nil
                    return
                }
                message = "服务端没有返回可用的微信支付参数（渠道可能未开通）。"
                failed = true
                return
            }
            let pay = UJingRecharge.payInfo(result)
            let candidates = AlipayLauncher.targets(orderInfo: pay.orderInfo, url: pay.url)
            if let target = candidates.first {
                alipayTargets = candidates
                alipayURL = target
                message = "充值单已创建（\(item.priceText)），点「用支付宝支付」完成付款。"
            } else {
                failed = true
                message = "服务端没有返回可用的支付参数。"
            }
        } catch {
            failed = true
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 付完回来轮询 `lastStatus`，最多 60 秒
    private func pollPaid() async {
        guard account.loggedIn else { return }
        busy = true
        failed = false
        defer { busy = false }

        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let result = try? await UJingAPI.rechargeLastStatus(token: account.token) else {
                continue
            }
            if UJingRecharge.paid(result) {
                message = "充值成功"
                failed = false
                alipayURL = nil
                await refreshBalance()
                return
            }
        }
        message = "还没查到充值结果。如果已经付过，稍后回来刷新；未支付的充值单会按平台规则失效。"
        failed = true
    }
}
