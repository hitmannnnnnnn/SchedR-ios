# SchedR iOS

[SchedR](https://gitee.com/A3238267611/SchedR)（Android，MIT）的 iOS 移植工程。

原项目覆盖课表、日程、成绩、统计、电费、洗衣、饮水、洗浴、图书馆座位预约等校园日常。
本仓库把它的**数据层与业务逻辑**移植到 Swift，界面全部重写。

> **这是一个个人项目，与任何学校官方无关。**
> 它通过学校公开的教务/校园服务页面读写数据，那些接口随时可能变化或关闭。

---

## 这是什么、不是什么

**是**：一个能在 iPhone 上看课表、看今天上什么课、记录作业、查成绩、看电费与洗衣订单、
预约图书馆座位并扫码签到的客户端。数据全部存在本机（JSON 文件 + Keychain），
没有服务器，没有账号上传。

**不是**：刷课、代签、自动提交作业这类工具。这类功能一律不做。

---

## 现在能用什么

| 模块 | 状态 | 说明 |
|---|---|---|
| 教务登录 / 同步课表 | ✅ | URP 协议（天津工业大学 `jwxs.tiangong.edu.cn`），支持图形验证码 |
| 课表（整周网格） | ✅ | 顶部周条（每周七点标出有课的星期，点哪周跳哪周）、表头「周几 + 日号」且今天实心圆、教室单独一行常显、「现在」红线并压暗已上完的课、今日高亮、节假日标注、点课看详情、隐藏课程、手动加课、调课/停课 |
| 日程（今日时间轴） | ✅ | 正在上的课、剩余时间、下一节倒计时、今日节次点阵 |
| 上课提醒 | ✅ | 本地通知，按 60 条预算滚排未来 21 天 |
| 桌面小组件 | ✅ | 今日课程 |
| 成绩 / 考试 | ✅ | 页面抓取解析；会话过期时可一键重新登录（弹验证码） |
| 学业统计 | ✅ | 类型画像、空闲时间块、作息健康指数、课程坐牢指数 |
| 电费 | ✅ | 余额查询 + 缴费入口（缴费在网页完成） |
| U净 · 饮水 | ✅ | 扫码 → 校验设备 → 下单 → 轮询状态；显示取水码与历史订单 |
| U净 · 洗衣 | ✅ | 扫码 → 选套餐（含洗衣液/消毒液加购）→ 下单 → 支付参数 |
| U净 · 吹风机 | ✅ | 扫码 → 选设备/套餐 → 下单 → 支付参数 |
| U净 · 洗浴 | ✅ | 澡堂选择（按区片分组、数字排序）、用水码设置/更新、按时长激活 |
| U净 · 小票充值 | 🟡 | 档位选择、建单、支付参数都通；**支付本身受下述限制** |
| U净 · 支付 | ❌ | 见「支付为什么做不到」——不是没写，是平台侧不放行 |
| 图书馆座位预约 | ✅ | 选时段（可多选连续时段）、座位号/座位图、提交预约（签名与风控按页面流程复刻） |
| 座位签到 | ✅ | 扫码后在网页内完成签到/回座；退座、签退、取消走接口；我的预约可折叠看历史 |
| 好友课表 | 🟡 | 用对方账号抓一份课表（需对方账号 + 验证码） |
| 课程笔记 / 作业 | ✅ | 三类笔记 + 到点提醒 |
| 学习通 | 🟡 网页接入 | WKWebView + 定向入口；**不做原生私有协议解析** |
| 备份 / 恢复 | ✅ | 自写 ZIP，支持导入 Android 端生成的压缩包 |
| 考研院校库 | ✅ | 离线数据 + 搜索 |
| 自检 | ✅ | 内嵌 Python、数据目录、App Group、通知权限、版本，报告可复制 |
| 新手引导 | ✅ | 五步 |

图例：✅ 完成 · 🟡 部分完成 · ❌ 做不到

---

## 支付为什么做不到

这是本项目唯一「功能写了但用不了」的部分，原因是平台侧的强制要求，不是代码问题。
两条通道都实测过：

**支付宝**

服务端 `payment/arguments?channel=alipay` 返回的是 `alipay.trade.app.pay` 的 orderInfo
（已百分号编码，空格为 `+`）。不集成官方 SDK 时只能用
`alipays://platformapi/startapp?appId=20000067&url=<orderInfo>` 唤起，实测：

- 原样透传 / 解码再编码 / 双重编码 / 最小转义，四种形态**都是白屏**；
- 白屏不是编码错（四种都试过），而是收银台解析不出这单。

**微信**

`channel=wechatPay` 能拿到 `appid / partnerid / prepayid / noncestr / timestamp / sign`，
`weixin://app/<appid>/pay/?…` 也能把微信拉起来，但微信提示：

> 商户支付下单id非法

也就是说：**prepayid 是为 U净 官方 App/小程序签发的**，与本 App 的 Bundle ID 不匹配。

**结论**：App 支付要求「开放平台应用登记 + 与商户绑定」，自签名安装的第三方 App
做不到这一点。所以界面会明确显示上面这些原因，并指引到 U净 官方渠道付款，
而不是留一个点了没反应的按钮。

> 订单本身是有效的（订单号、金额、加购项都对）。缺的只是「付款」这一步。

---

## 诚实的限制

1. **教务主链路已在真机验证**（登录、同步、课表、日程、成绩、考试）。
   但接口属于学校私有页面，改版即失效。
2. **U净 的写操作已验证**：饮水下单、洗衣扫码识别与下单、洗浴激活、
   用水码设置。**支付无法完成**（见上节）。
3. **座位预约已在真机走通**：预约成功、我的预约可查、取消生效、扫码签到打开签到页。
   座位图（`seatgrid`）服务端对本校返回空数组，因此退化为按容量排列 + 真实占用标灰。
4. **没有 UI 自动化测试。** 685 个单元测试覆盖的是纯逻辑（周次、空闲块、加密、
   ZIP、解析器、提醒排期、签名、二维码解析等），界面本身只经过编译验证 + 真机点击。
5. **学习通不做原生解析。** 上游那套依赖 `mooc1-api.chaoxing.com` 的私有接口与 HTML 正则，
   服务端一改就失效；且提交作业有副作用。此处只提供网页容器。
6. **iOS 端不能签名。** 仓库只产出未签名 IPA，需要你自己的 Apple ID 自签安装
   （免费账号 7 天有效、最多 3 个 App，且**不支持 App Group**，小组件会是空的 → 用 nowidget 包）。

---

## 技术要点

- **SwiftUI**（iOS 17+），界面全部自绘，无第三方 UI 依赖
- **XcodeGen**：`project.yml` 生成工程，`.xcodeproj` 不入库
- **内嵌 CPython 3.12**（[Python-Apple-support](https://github.com/beeware/Python-Apple-support)）：
  教务登录与页面解析在 Python 侧（`App/Resources/python/urp_bridge.py`，2180 行），
  Swift 通过自写 C 桥调用
- **持久化**：JSON 文件（原子写）+ Keychain；App Group 共享给小组件
- **WidgetKit / UserNotifications / VisionKit / WebKit**
- 规模：Swift 约 19,900 行，测试 685 个

---

## 构建

需要 macOS + Xcode 16 及以上。

```bash
# 1. 生成工程（不提交 .xcodeproj）
brew install xcodegen
xcodegen generate

# 2. 取内嵌 CPython（约 30 MB，构建产物不入库）
bash scripts/fetch-python.sh

# 3. 打开工程
open SchedR.xcodeproj
```

跑测试：

```bash
xcodebuild test \
  -project SchedR.xcodeproj \
  -scheme SchedR \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

### 装到真机（无需 Mac）

仓库的 GitHub Actions 会自动产出**未签名 IPA**（`.github/workflows/ipa.yml`）：

1. Actions → **Unsigned IPA** → 最新一次运行 → Artifacts
2. 下载 `SchedR-unsigned.ipa`（含小组件）或 `SchedR-unsigned-nowidget.ipa`
3. 用 Sideloadly / AltStore 以你自己的 Apple ID 签名安装

> 免费 Apple ID：7 天需要重签一次，最多 3 个 App，**不支持 App Group**，
> 所以小组件不会显示内容 —— 这时用 nowidget 包更省事。

---

## 目录结构

```
App/
  Sources/
    Data/            # 数据层：模型、解析、存储、仓库
      UJing/         # U净：API、订单、加购、二维码、支付拉起
      Seat/          # 座位：API、签名、时段、座位图、预约排序
      Schedule/      # 课表：周次、有效课程、空闲块、日程构建
    Features/        # 界面：每个业务一个目录
    PyBridge/        # CPython 桥（C + Swift）
  Resources/python/  # 教务侧 Python 实现
Tests/               # 685 个单元测试（纯逻辑）
scripts/             # fetch-python.sh 等
project.yml          # XcodeGen 配置
```

---

## 许可

MIT，与原项目一致。
