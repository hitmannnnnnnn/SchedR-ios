# TGYou

<p align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="160" alt="TGYou 应用图标">
</p>

把课表、空闲教室、图书馆座位和校园生活服务放在一起的 iPhone 校园助手。

基于 [SchedR Android](https://gitee.com/A3238267611/SchedR) 移植，使用 **SwiftUI + 内嵌 CPython** 实现。本项目原名 SchedR iOS，现更名为 **TGYou**。目前主要适配**天津工业大学**，最低支持 **iOS 17**。

[![iOS 构建与测试](https://github.com/hitmannnnnnnn/TGYou/actions/workflows/ios.yml/badge.svg)](https://github.com/hitmannnnnnnn/TGYou/actions/workflows/ios.yml)
[![IPA 构建](https://github.com/hitmannnnnnnn/TGYou/actions/workflows/ipa.yml/badge.svg)](https://github.com/hitmannnnnnnn/TGYou/actions/workflows/ipa.yml)

[安装与下载](#安装与下载) · [功能介绍](#功能介绍) · [使用条件与限制](#使用条件与限制) · [开发与验证](#开发与验证)

> 个人开发的非官方客户端，不代表学校或所接入的平台。业务请求直接访问对应服务，功能可用性受账号权限、服务端规则和接口变化影响。

## 当前版本

**2.1.83（239） · 2026-12-10**

最近完成：

- **企业微信链接编码**：针对客户端拒绝链接，改为完整编码嵌套缴费网址；仍待真机验证，不承诺已解决外部打开限制。

- **企业微信缴费跳转试验**：新增携带学校缴费网址的企业微信唤起入口，外部 iOS 能否到达指定页面仍待真机确认，不代表已验证缴费成功。

- **洗衣机名称**：不再显示完整内部 ID，旧记录自动转为简短本机别名；支持左滑重命名，手动名称优先保留。

- **洗衣体验**：最近订单收进独立页面，新建订单保存后支持返回恢复与状态刷新；从支付宝返回可重新查单及重试，扫码保存账号隔离的常用洗衣机。名称缺失时显示本机别名，可左滑重命名。

- **洗衣支付修正**：兼容上游 channels 数据、保留支付分支，仅保留服务端提供的支付宝渠道并优先直达链接通道；移除洗衣微信支付。实际付款仍待真机验证。

- **U净洗衣**：恢复洗衣入口，复用扫码、套餐、确认下单和订单历史；支付渠道和支付成功以服务端真实返回为准，实际支付待真机验收。

- **移除电费缴纳**：因微信身份校验限制，删除缴费入口、专用自动登录和网页会话代码；更新后启动会清理此前保存的独立缴费凭据，电量查询与刷新保留。

- **我的与提醒**：同步区仅保留启动自检；新增关于此应用（作者 Hitman）；新配置默认课前 20 分钟提醒，已有设置保留，补齐通知小尺寸图标资源。

- **今日日程**：小组件标题更新，有效快照显示教学周；无可用快照统一显示“日程待同步”。小组件读取仍需要签名保留一致的 App Group 共享权限。

- **桌面小组件**：深浅色紫色渐变、日期与周次分层，时间／课程／地点清晰排列；无课状态重新设计，未同步或旧快照提示更新。

- **TGYou 品牌**：项目、应用显示名和 GitHub 仓库统一更名，使用新的紫色应用图标；保留原应用标识与本地数据存储方式。

- **查询传输**：启用 gzip 与 TLS 配置复用，空闲教室不再额外请求课表探活；保持原有整日状态与一小时缓存，超时提示可定位到具体请求阶段。

- **隐私清理**：移除远程验证码 OCR 客户端、自动识别登录及服务探测入口，保留手输验证码；安装包增加旧资源残留检查。

- **空闲教室**：支持东、西区楼栋筛选；补充经官网单楼查询核实的容量版本。已查询日期在一小时内复用缓存与楼栋索引，切回时不等待其他日期的网络查询。
- **座位预约**：改用起始时间、结束时间；修正三位座位编号的占用匹配，计入停用座位，查询失败时禁止选座。
- **校园信息**：今日课程、电量摘要，以及两排三列的六个入口；日程从今日课程卡片进入。

最近一次[编译与测试](https://github.com/hitmannnnnnnn/TGYou/actions/runs/48545083515)通过：**774 项测试，3 项跳过，0 失败**；Python 协议自检通过。[对应 IPA 构建](https://github.com/hitmannnnnnnn/TGYou/actions/runs/48545083573)已核验包含 66 个真机 Python 扩展、0 个模拟器扩展。

这些结果验证编译、解析和业务逻辑，不代表所有外部平台、所有设备场景都已通过真机验收。

## 功能介绍

### 课表与学习

| 功能 | 当前能力 |
| --- | --- |
| 教务登录 | URP 登录、图形验证码、同步课表；会话过期后重新登录 |
| 日程表 | 整周网格、周次切换、今日高亮、当前时间线、课程详情与教室信息 |
| 今日课程 | 首页查看后续课程，点击进入今日时间轴 |
| 课程管理 | 手动加课、隐藏课程、调课与停课记录、课程笔记和作业提醒 |
| 上课提醒与小组件 | 本地课程通知、今日课程桌面小组件；小组件受签名能力影响 |
| 成绩与考试 | 成绩、绩点和考试安排；登录成功后自动重新查询 |
| 学习工具 | 学业统计、好友课表、离线考研院校库、学习通网页入口 |
| 数据管理 | 本地备份与恢复、导入兼容的 Android 端备份、运行自检 |

好友课表需要对方授权并配合登录。学习通课程与作业主要通过网页访问，不提供刷课、代签或自动提交作业。

### 空闲教室

- 支持**东区、西区**，按楼栋选择，教室编号自然排序。
- 支持**今天、明天、后天、自选日期**；自选日期自动匹配学期和教学周。
- **按教室**查看全天已查询的空闲状态；**按节次**勾选第一节至第十节，筛选在所选节次均空闲的教室，同时保留完整状态格。
- 楼栋归属由内置目录本地匹配，**目录本身不代表空闲**；空闲状态来自教务真实响应。
- 成功且包含节次的快照缓存 **1 小时**，按账号、学校、校区和绝对日期隔离，读取不续期。切楼与筛选不联网；登录成功、下拉刷新会重新请求。
- 自选日期首次需要逐节、分页查询整个校区，等待时间可能较长；任一节或分页失败，不交付不完整的全天快照。

教务没有返回某个节次时，会提示不可查询；不能将缺失数据解释为教室空闲。新的名称或未经核实的容量变化会提示结果不完整。无法区分具体楼栋的记录按现有规则归入“体育场”展示类别，不猜测物理归属。

### 图书馆座位

先登录学习通，再选择日期、区域、**起始时间和结束时间**，通过座位编号列表选座。

- 依据官网全天预约区间计算所选时间的占用，统一匹配 `001` 与 `1` 等编号。
- 已预约、停用座位不可选；占用读取失败时停止选座。
- 打开选座和提交预约前重新核对占用；最终是否预约成功以服务端结果为准。
- 提供我的预约、取消、退座等操作，扫码签到进入对应网页流程。

当前已验证的是本校编号式座位配置，显示的编号排列不等同于真实座位平面图。最新占用修复已通过真实响应回放和单元测试，更新后的实际预约流程仍需真机验收。

### 校园生活

| 功能 | 当前能力与边界 |
| --- | --- |
| 宿舍电费 | 剩余电量、每日用电、手动刷新；App 在前台时检查读数是否超过一小时并自动刷新，后台不承诺准点更新 |
| U净 | 当前主页显示余额，提供**喝水、洗澡、洗衣**三个入口，以及刷新余额、退出登录 |
| 喝水 | 扫码识别设备后回到取水页，取水码、余额与近期订单；取水会产生真实订单和扣费 |
| 洗澡 | 澡堂选择、用水码设置与更新、激活及取消；实际可用性由平台规则决定 |
| 扫一扫 | 识别二维码、条形码，并按对应功能处理 |

吹风机和充值的部分底层代码仍保留，但**不作为当前 U净 主页已开放功能**。本项目尚未完成 U净 的支付宝、微信支付闭环，宿舍电费提供查询、读数刷新及待真机验证的企业微信定向跳转，不提供内嵌缴费登录或付款流程，付款仍由官方平台处理。

### 快递取件

接入**拼多多、淘宝、京东、顺丰**四个平台，通过各自官方网页登录并分别保存登录状态。

- 横向切换平台，查看身份码；支持点击放大、横向展示，数字在码下方居中。
- 当前显示平台的身份码每 **60 秒尝试刷新**，保留手动刷新；离开页面或进入后台暂停自动刷新。
- 支持的平台查询包裹信息；京东当前接入身份码，未接通包裹查询。
- 60 秒是客户端刷新间隔，不代表平台承诺的身份码有效期。登录过期、风控和接口错误会如实显示。

四个平台的全部登录、身份码和包裹场景尚未完成逐项真机验收。接入实现与已知限制见 [快递模块说明](docs/EXPRESS.md)。

## 安装与下载

当前通过 GitHub Actions 分发**未签名 IPA**，需要自行签名安装。

1. 打开 [Unsigned IPA](https://github.com/hitmannnnnnnn/TGYou/actions/workflows/ipa.yml)，选择最近一次成功构建。
2. 在 **Artifacts** 下载 `TGYou-unsigned-ipa` 并解压。
3. 按签名环境选择安装包，用 Sideloadly 等工具签名安装。

| 安装包 | 适用情况 |
| --- | --- |
| `TGYou-unsigned-nowidget.ipa` | 不包含桌面小组件；普通侧载优先选择 |
| `TGYou-unsigned.ipa` | 包含小组件；需要签名配置支持扩展及 App Group |

Actions 产物当前保留 **14 天**，下载可能需要登录 GitHub。签名有效期和可用能力取决于所用账号及工具；侧载成功不等于已具备 App Store 发布条件。

## 使用条件与限制

- **学校适配**：当前主要针对天津工业大学，不承诺兼容其他学校的教务、教室和座位服务。
- **分别登录**：教务、学习通、U净、快递平台使用各自登录状态；其中一个登录成功不代表其他服务也已登录。
- **实时数据**：缓存用于减少重复请求；座位占用、账户余额、身份码和订单结果仍以平台最新响应为准。
- **接口稳定性**：第三方页面改版、验证码、账号权限、校园网络或风控都可能影响使用。解析失败会报告失败，不用默认空表冒充正常结果。
- **设备验收**：现有自动测试主要覆盖解析器、时间计算、缓存、签名与数据处理；没有覆盖全部交互的 UI 自动化测试。

## 数据与隐私

项目不提供自建业务后端；登录和查询由设备直接访问对应学校或服务平台。

- 教务验证码由用户手动输入；已移除遗留的远程 OCR 客户端和自动识别入口，不将验证码图片发送到远程识别服务。
- 课表、设置、缓存、笔记和备份等保存在本机；教务密码以 AES-GCM 加密后保存，密钥由 Keychain 管理；各服务的 Cookie、令牌按模块在本地维护。
- 使用第三方功能时，对应服务仍会收到完成登录或业务请求所必需的数据。“本地保存”不代表离线运行或不向服务方发送请求。
- 教室归属目录只以**密文**保存在仓库，可信 CI 在打包前解密；GitHub 不提供目录明文和解密密钥。安装包运行时需要使用解密后的目录，这不等同于安装包不可提取。
- 提交 Issue、截图或抓包前，请删除学号、手机号、密码、Cookie、令牌、订单号和设备标识。不要将原始 HAR 直接公开上传。

## 开发与验证

### 技术栈

| 部分 | 实现 |
| --- | --- |
| 界面 | SwiftUI，iOS 17+，Swift 5.10 |
| 教务协议与解析 | 内嵌 CPython 3.12，通过 C / Swift 桥调用 |
| 工程生成 | XcodeGen；`project.yml` 是工程配置来源，生成的 `.xcodeproj` 不入库 |
| 存储 | JSON 原子写入、Keychain、App Group |
| 系统能力 | WidgetKit、UserNotifications、VisionKit、WebKit |
| 验证与交付 | GitHub Actions：模拟器编译与测试、Python 协议自检、真机 IPA 构建 |

不使用 SPM 或 CocoaPods，不引入第三方 Swift 依赖。Python 运行时通过 [Python-Apple-support](https://github.com/beeware/Python-Apple-support) 准备。

### 本地构建

需要 macOS、Xcode 16+ 和 XcodeGen：

```bash
brew install xcodegen
bash scripts/fetch-python.sh
xcodegen generate
open TGYou.xcodeproj
```

**私有资源说明**：公开源码不包含教室目录明文。完整构建和私有目录回归测试需要维护者授权的目录资源；可信 CI 使用 `CLASSROOM_CATALOG_KEY` Secret 运行 `scripts/classroom-catalog.ps1` 恢复。Fork 不会继承该 Secret，不能直接复现完整空闲教室功能。请勿将密钥或目录明文提交到仓库。

Swift 编译与测试：

```bash
xcodebuild build -project TGYou.xcodeproj -scheme TGYou \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
xcodebuild test -project TGYou.xcodeproj -scheme TGYou \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

Python 协议自检可在 Windows、macOS 或 Linux 运行，完整自检需要先恢复私有测试资源：

```bash
# macOS / Linux
PYTHONPATH="$PWD/App/Resources/python" python Tests/python/test_urp_bridge.py
```

```powershell
# Windows PowerShell
$env:PYTHONPATH = Join-Path $PWD 'App/Resources/python'
python Tests/python/test_urp_bridge.py
```

成功末行是 `ALL PYTHON CHECKS PASSED`。外部 PR 无私有资源时，CI 会显式跳过对应私有目录检查，不将其计作完整验证。

纯文档修改不会触发 macOS 构建。详细开发约束见 [AGENTS.md](AGENTS.md)，历史决策与后续工作见 [HANDOVER.md](HANDOVER.md)。

### 目录结构

```text
App/
  Sources/
    Data/              模型、协议、存储、缓存与仓库
      Classroom/       空闲教室、本地分类与日期缓存
      Seat/            起止时间、占用、预约与签到
      Express/         快递平台登录、身份码与包裹
      UJing/           U净设备、余额与订单
    Features/          各业务 SwiftUI 页面
    PyBridge/          CPython 调用桥
  Resources/
    python/            教务 Python 实现
    express/           快递签名资源与许可证
Shared/                App 与小组件共享类型
Widget/                今日课程小组件
Tests/                 Swift / Python 测试及脱敏样本
private/               教室目录密文
scripts/               运行时准备、私有资源恢复等
.github/workflows/     编译、测试与 IPA 交付
project.yml            XcodeGen 工程配置
```

## 开源许可与致谢

项目使用 [MIT License](LICENSE)。

- [SchedR Android](https://gitee.com/A3238267611/SchedR)：原始项目与业务实现参考。
- [MaShangQu-APP](https://github.com/njpemo/MaShangQu-APP)：快递聚合实现参考；移植资源保留[原项目许可证](App/Resources/express/LICENSE-MaShangQu.txt)。
- [Python-Apple-support](https://github.com/beeware/Python-Apple-support)：Apple 平台 Python 运行时支持。

开源许可证覆盖相应代码，不代表学校或第三方服务对本客户端的官方背书或接口使用授权。
