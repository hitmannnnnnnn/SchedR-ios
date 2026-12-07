# HANDOVER.md

给接手者的完整交接说明。配套文件：`AGENTS.md`（长期开发指令）。本文件只写**背景、决策、进度、坑**，不写凭据。

生成时间：2026-12-07 ｜ 仓库 HEAD：`469db40` ｜ 提交数：214 ｜ 分支：`main`

---

## 1. 一分钟了解

- **是什么**：Android 开源 App [SchedR](https://gitee.com/A3238267611/SchedR)（MIT）的 **iOS 移植版**。原版用 Java/Kotlin，本项目把**数据层与协议逻辑**移植到 Swift + 内嵌 CPython，**界面全部重写**（SwiftUI）。
- **给谁用**：作者本人（天津工业大学学生）。目标不是做通用产品，而是「把 Android 版能干的活，在 iPhone 上干成」。
- **谁在开发**：用户只做产品决策与真机验收（Windows 电脑，没有 Mac），AI 代理负责全部编码。
- **仓库**：<https://github.com/hitmannnnnnnn/SchedR-ios>（public，MIT）
- **产物**：GitHub Actions 产出的**未签名 IPA**，用户用 Sideloadly 以自己的 Apple ID 侧载到真机。iOS 侧无签名能力，这是唯一交付通道。

---

## 2. 项目边界（用户明确划定的线）

**做**：课表、日程、成绩、考试、学业统计、电费、U净（饮水/洗衣/吹风机/洗浴/充值）、图书馆座位预约与签到、好友课表、课程笔记与作业、学习通网页入口、备份恢复、考研院校库、自检、新手引导、桌面小组件、上课提醒。

**不做**（上游有也不移植）：刷课、代签、自动交作业、任何需要伪造客户端身份去绕过的功能。

**做不到**（平台侧限制，非代码问题）：U净 的**支付**（支付宝/微信都要求开放平台应用登记）；电费**在线缴费**（学校平台的 `blade-auth/oauth/token` 路由在后端就是 404）。

---

## 3. 运行环境

### 3.1 开发机（当前实际形态）

| 项 | 值 |
|---|---|
| 主机 | Windows 11，无 Mac，无 Xcode |
| 编辑器 | 任意（用户通过 AI 代理改代码） |
| 编译/测试 | **全部在 GitHub Actions 的 `macos-15` runner 上跑** |
| 网络 | 需要代理访问 GitHub（Clash Verge / mihomo，HTTP 代理 `127.0.0.1:7898`，此端口由 `.tools/start-proxy.ps1` 拉起） |
| git | 便携版 MinGit，在 `<workspace>/.tools/git/cmd/git.exe`；配置用 `-c` 内联注入，不写全局配置 |
| Python（本地跑测试用） | 3.11+，只需标准库 |

> 工作区根目录（`default-workspace`）里除了本仓库，还放着上游源码 `SchedR-src`、工具目录 `.tools`。**只有 `SchedR-ios` 是本项目**，工作区根目录其他内容是别人的杂项文件，不要动。

### 3.2 构建依赖

- macOS 14+/Xcode 16+，**XcodeGen**（`brew install xcodegen`）
- 内嵌 CPython：`Frameworks/Python.xcframework`，由 `scripts/fetch-python.sh` 从 Python-Apple-support **3.12-b13** 下载生成（约 30 MB，**不入库**，已 gitignore）
- 无任何第三方 Swift 依赖

### 3.3 本地/CI 命令

```bash
# 生成工程（.xcodeproj 不入库）
xcodegen generate

# 取 CPython 运行时（含真机 + 模拟器两套扩展模块）
bash scripts/fetch-python.sh

# 编译 + 单元测试
xcodebuild test -project SchedR.xcodeproj -scheme SchedR \
  -destination "platform=iOS Simulator,name=iPhone 16"
```

```bash
# Python 侧自测（任何平台都能跑，最便宜的第一道关）
cd SchedR-ios
PYTHONPATH="$PWD/App/Resources/python" python Tests/python/test_urp_bridge.py
# 期望末行：ALL PYTHON CHECKS PASSED
```

---

## 4. 代码地图

```
SchedR-ios/
├── AGENTS.md                  # 长期开发指令（先读这个）
├── HANDOVER.md                # 本文件
├── project.yml                # XcodeGen 事实来源：3 个 target
├── README.md                  # 面向用户的说明（功能表、支付限制、构建步骤）
├── docs/
│   ├── CI.md                  # CI 设计与计费取舍
│   ├── PORTING-NOTES.md       # 上游→iOS 的移植笔记（协议对照）
│   └── PYTHON-API.md          # Swift ↔ Python 桥的调用契约
├── App/
│   ├── Info.plist
│   ├── Resources/
│   │   ├── python/            # ★ 教务协议实现（CPython 侧，随包发布）
│   │   │   ├── urp_bridge.py      # 133 KB，全部教务接口 + 解析（主力）
│   │   │   ├── schedule_bridge.py # 课表转换入口
│   │   │   ├── urp_json.py        # JSON 出口工具
│   │   │   ├── requests.py        # 极简 HTTP 客户端（urllib 封装）
│   │   │   ├── captcha_ocr.py     # 图形验证码 OCR
│   │   │   └── ocr_probe.py       # OCR 试验脚本
│   │   ├── pyhome/            # fetch-python.sh 生成，gitignore
│   │   ├── kaoyan/            # 离线考研院校数据
│   │   └── SchedR.entitlements
│   └── Sources/
│       ├── SchedRApp.swift / RootView.swift
│       ├── PyBridge/          # PyBridgeC.c + 桥接头 + PyBridge.swift
│       ├── Data/              # 数据层（见 §4.1）
│       └── Features/          # 界面，一个业务一个目录（见 §4.2）
├── Shared/                    # 主 App 与 Widget 共享类型（快照、配色）
├── Widget/                    # 桌面小组件（今日课程）
├── Tests/                     # 62 个测试文件 / 738 个 test 函数
│   ├── Fixtures/              # ★ 真实抓包样本（作为资源打包）
│   └── python/                # Python 侧自测，不进 Xcode 构建
└── scripts/
    ├── fetch-python.sh        # 下载 CPython，装真机/模拟器两套 .so
    └── ci.py                  # CI 里的辅助脚本（日志解析、产物核对）
```

规模：`App/Sources` 116 个 Swift 文件 / **20,499 行**；Widget+Shared 6 个 / 356 行；Python 6 个 / 3,926 行；测试函数 **738** 个（README 里写的 685 是旧数字）。

### 4.1 数据层 `App/Sources/Data/`

| 子目录/文件 | 作用 |
|---|---|
| `Schedule/` | 周次计算、有效课程推导、空闲块、日程构建、调课停课 |
| `UJing/` | U净：API 客户端、饮水订单流程、洗衣/吹风机订单、洗浴动作、澡堂分组、支付拉起 |
| `Seat/` | 图书馆座位：API、签名、时段、座位图、预约 |
| `Classroom/` | 空闲教室：Repository + 解析（当前未打通，见 §6.1） |
| `Power/` | 电费：余额、每日趋势、缴费入口 URL |
| `Friends/` `Study/` `Kaoyan/` | 好友课表、学习通网页、考研库 |
| `Settings/` `Storage/` `Security/` `Backup/` | 设置项、JSON 原子存储、Keychain、ZIP 备份 |
| `Models.swift` | 课表/课程/节次时间等核心模型（含校内 10 节作息默认值） |
| `ScheduleRepository.swift` | 课表仓储；`PythonArgument` 是它的**嵌套类型** |
| `SelfCheck.swift` `Diagnostics.swift` | 自检与诊断 |

### 4.2 界面层 `App/Sources/Features/`

`Home`（首页卡片）· `Welcome`（五步引导）· `Login`（教务登录 + 验证码）· `Schedule`（周网格课表，最复杂）· `Agenda`（今日时间轴）· `Settings` · `UJing`（取水/洗衣/吹风机/澡堂/充值）· `Seat` · `Power` · `Classroom` · `Study` · `Friends` · `Reminders` · `Scan` · `Navigation`

---

## 5. 架构与数据流

```
SwiftUI View
   ↓ 调仓储
Repository（Swift，纯逻辑，可单测）
   ↓ PyBridge.call(func, args)
PyBridgeC.c（C 桥，单串行队列）
   ↓
CPython 3.12（App/Resources/python/*.py）
   ↓ HTTP（urllib + 学校 Cookie 会话）
学校站点（jwxs.tiangong.edu.cn / U净 / 图书馆 / 电费平台）
```

- **参数编码**：桥用前缀传参 —— `s:` 字符串、`i:` 整数、`b:` 布尔。返回值统一是 JSON 字符串。
- **状态**：Cookie 会话在 Python 侧内存 + 落盘；用户密码进 Keychain；业务数据进 JSON 文件（`JsonFileStore`，原子写）。
- **App Group**：`group.com.schedr.app`，主 App 写快照、Widget 读；取不到容器时回退到 Application Support（免费 Apple ID 侧载时 App Group 不可用）。
- **为什么教务协议在 Python 而不是 Swift**：上游 Android 版的协议逻辑（登录、验证码、加密、页面解析）本来就是 Java 里的一坨字符串处理，移植成 Python 可以逐段对照、复用上游的解析策略；Swift 侧只保留「调用 + 建模 + 界面」。

---

## 6. 当前进度

### 6.1 进行中：空闲教室查询（唯一未打通的功能）

**现状**：界面、楼栋下拉、按节次/按教室两种展示、失败诊断全部就绪；**取不到任何教室数据**，界面显示「需要重新登录教务系统 / 解析失败」+ 可复制的 diag。

**已确认的事实（都有实测证据，别重复验证）**：
1. 数据**不在 HTML 里**。`/student/teachingResources/freeClassroom/today` 返回 651 KB～926 KB，`room_hits: 0`，页面是 JS 渲染的壳子。
2. **同一 URL 两次请求长度不同**（926,682 → 651,424），URL 上的参数（`rq`/`date`/`day`/`jzwbh`/`xqh`）**全被忽略**，四种参数组合返回长度完全相同 → 不能靠「带参数抓页面」拿数据。
3. 页面通过 XHR 取数，已探明两个接口：
   - `queryCodeCampusList` → `[{campusName:"东区",campusNumber:"02"},{西区,01},{北区,03},{师范大学校区,04},…]`（**已验证可用**）
   - `queryCodeTeaBuildingList?&xqh=02` → 楼栋列表，真实形状：`[{"id":{"campusNumber":"02","teachingBuildingNumber":"03"},"remark":"","teachingBuildingName":"机械学院楼"},…]`（用户已给出原文）
4. **点楼栋不发新请求**：选中「机械学院楼」后表格内容变化，但 Network 只重发了一次 `queryCodeTeaBuildingList`（2.2 kB）→ 数据在**首次页面加载时的某个 XHR** 里，或在渲染时另有接口且未被捕获。
5. cookie `selectionBar=1006002001` **不是楼栋选择器**（切换楼栋后不变），已证伪。
6. `/today` 页只引用 8 个第三方脚本（jQuery 3.4.1、jquery-migrate、jquery.mobile、ace-extra、html5shiv、respond、My97DatePicker），**没有本项目自己的业务 JS 引用**（业务脚本在页面内联或被别的机制加载）→ 接口名必须在**内联脚本**里找。

**已在代码里做好的准备（`469db40`）**：
- `_classroom_js_hints(html)`：从内联脚本抠出所有 `/student/...` 路径、`freeClassroom/xxx`、以及形如 `queryXxx`/`listXxx`/含 classroom 的字符串，外加 `selectionBar` 前后 400 字上下文 → 写进 `diag.js_hints`；
- `diag.building_tries`：楼栋请求的 endpoint/status/len/count/snippet/异常文本（以前被 `except: continue` 静默吞掉）；
- `data_names` 白名单：只把含 classroom/freeroom/room 的候选名字拿去试数据接口。

**下一步该做什么**（按性价比排序）：
1. 让用户装最新 IPA，把新 diag 里的 `js_hints.paths` / `js_hints.names` / `selectionBar` 上下文贴回来 —— 数据接口名极可能就在里面。
2. 若 hints 里没有：让用户在浏览器打开 F12 → Network → **勾选「保留日志」→ 刷新页面** → 把第一条（页面加载时）的 XHR 列表截图或 HAR 保存发来。这是**唯一可靠**的取接口方式。
3. 楼栋解析本身已可用（用户给的 JSON 在本机解析验证通过），但 App 内仍返回 0 条且无 `building_tries` —— 重装新包后看 `building_tries` 才能确定是接口没调、还是异常被吞。
4. 教学楼**只做东区（02）/西区（01）**，北区（03）、师范大学校区（04）**按用户要求不做**。

### 6.2 已完成（真机验证过的）

教务登录/同步/课表/日程/成绩/考试；课表整周网格（周条、今日圆点、教室常显、现在红线、节假日、隐藏课程、手动加课、调课停课、全部设置收进「更多」菜单）；今日日程时间轴；上课提醒；桌面小组件；学业统计；电费余额与趋势；U净 登录/取水码设置/饮水下单/洗衣扫码与下单/洗浴澡堂选择与激活/吹风机下单（**支付除外**）；图书馆座位预约 + 取消 + 扫码签到；课程笔记与作业提醒；备份恢复（含导入 Android 备份）；考研院校库；自检；五步引导。

### 6.3 明确不做的

- **U净 充值**：用户明确「充值不做」（`RechargeView` 仍在，但这是历史遗留，可删可留）。
- **吹风机 BLE 直连**：上游 Android 用蓝牙连吹风机（Cypress 20736 服务，特征值 `195FB501…`/`27BF7B55…`/`6E2C0961…`/`239B91E2…`，握手 `00010100FFFFFFFF`，`dataReport` 先于 ACK）。iOS 侧**刻意未实现**：①`startWash` 在未支付时返回 `data:null`；②吹风机支付是支付宝-only，iOS 无法完成支付；③iOS 拿不到对端 MAC，只能让用户从列表选设备。要做的前提是先解决支付。
- **学习通原生协议**：只做 WKWebView 容器 + 定向入口。

---

## 7. 已知 Bug / 限制（诚实清单）

| # | 现象 | 性质 |
|---|---|---|
| 1 | 空闲教室取不到数据 | 未完成（§6.1） |
| 2 | U净 支付无法完成 | 平台限制：支付宝要求开放平台应用登记；微信 prepayid 与 Bundle ID 不匹配（「商户支付下单id非法」） |
| 3 | 电费在线缴费「请求未授权」 | 学校平台后端路由 404（`blade-auth/oauth/token` → `platformserver` 404），非 App bug |
| 4 | 座位图 `seatgrid` 对本校返回空数组 | 服务端行为，退化为按容量排序 + 真实占用标灰 |
| 5 | 好友课表需要对方账号 + 验证码 | 设计限制 |
| 6 | 免费 Apple ID 侧载时小组件为空 | App Group 不可用，用 `nowidget` 包更省事 |
| 7 | 用 API 触发 IPA 构建 403 | token 缺 `workflow` scope；改为编辑 `ipa.yml` 触发 |
| 8 | 无 UI 自动化测试 | 738 个单测只覆盖纯逻辑，界面靠编译 + 真机点 |

---

## 8. 测试与 CI

- **单测**：738 个 `test` 函数，62 个文件，纯逻辑（周次推导、空闲块、加密、ZIP、解析器、提醒排期、签名、二维码、座位可用数、澡堂分组、自检……）。
- **样本**：`Tests/Fixtures/` 放的是**真实抓包**（教务页面、U净 响应、座位响应）。新写解析器必须配真实样本，禁止编造。
- **CI**：`.github/workflows/ios.yml`，push 到任意分支触发（`.md`/`docs/**` 被 `paths-ignore` 跳过，省 macOS 计费）。两个 job：macOS 上 `xcodebuild build + test`（iPhone 16 模拟器），Ubuntu 上跑 `scripts/ci.py` 的 Python 检查与打包断言。
- **出包**：`.github/workflows/ipa.yml`，`workflow_dispatch` + 改自身文件即触发；产出两个 artifact：`SchedR-unsigned.ipa`、`SchedR-unsigned-nowidget.ipa`。
- **产物核对（必做）**：`lib-dynload` 里 `*-iphoneos.so` ≥ 60（当前 66）、`*-iphonesimulator.so` = 0；`lib-dynload-sim` 反之。**真机 `No module named 'math'` 事故就是这里翻的车。**

---

## 9. 关键决策记录（含理由，别推翻）

| 决策 | 理由 |
|---|---|
| 内嵌 CPython 而不是全部用 Swift 重写协议 | 教务协议是大量页面/表单/加密细节，Python 可逐段对照上游 Java 实现，移植风险最低；代价是包体 +30 MB、真机扩展模块必须分真机/模拟器两套 |
| `.py` 目录用 XcodeGen 的 `type: folder` | 否则文件被拍平到 bundle 根目录，`PYTHONPATH` 找不到，“No module named urp_bridge” |
| `fetch-python.sh` 装两套 `lib-dynload` | 只装模拟器版本会让真机 `import math` 失败（已发生） |
| 存储用 JSON 文件而非 CoreData | 备份/恢复要能直接读写 Android 端产物；调试时人可读 |
| App Group + Application Support 回退 | 免费 Apple ID 不支持 App Group，不能因为拿不到容器就崩 |
| 出两个 IPA（带/不带 widget） | 免费签名装不上带 App Group 的扩展 |
| U净 用水码接口 `h5:false` | 实测 `GET /api/v1/water/fixCode` → 401（路由存在）；`/api/v1/CA/water/fixCode` → 404 → 上游写的 `h5=true` 是错的 |
| 用水码先查再 create/update + 反向回退 | 账号已有码时 create 会报「创建异常」（已踩） |
| 座位「空闲数」自己按房间查占用 | 区域列表接口的 `available` 恒为 -1，那些数字是**容量**，不是空闲数（用户反馈「数字不变」） |
| 学期起始日按校历推算 | `termStartEpochDay == 0` 时 `currentWeek` 会返回 0（界面出现「第 0 周」），改为从 `TermCalculator.defaultTermStart` 推导并标记 `derived` |
| 课表用显式几何（`TimetableLayout`）而非 LazyVGrid | 需要同格重叠分道（`TimetableLanes`）、时间列三行、现在红线压暗已上完的课 |
| 作息时间用校内统一 10 节（08:20 起的真实时间表） | 用户提供，全校统一；不要改成占位值 |
| 刷新键与「更多」同排、课表设置全进菜单 | 用户明确要求：标题区不加其他东西，设置不占一大片 |

---

## 10. 用户偏好（照做，不要再问）

1. **不要编造数据**。查不到就说查不到，并给出可复制的原始响应。
2. **不要停下来**。连续推进，除非真的外部阻塞。
3. **不要问「要不要」**：界面/数值类改动直接按他给的值改。
4. **界面别堆解释文字**。他删过「常用操作」标题、所有「（付费）」后缀；说明只在必要处出现一次。
5. **术语用他的说法**：「澡堂」不是「洗浴门店」；「课表」不是「日程表」。
6. **课表排版按他给的图**：周条 + 「周几 + 日号」表头 + 教室单独一行 + 现在红线。
7. 报进展要**带证据**（数字、CI run 号、包内字节数），不要「应该可以」。

---

## 11. 迁移到 Codex 的清单

### 11.1 必须带走的（本仓库已包含）

- 全部源码、`project.yml`、`scripts/`、`.github/workflows/`、`Tests/`（含 Fixtures）
- `AGENTS.md`（Codex 原生就认这个文件名，会自动读）+ 本文件
- `README.md`（用户视角的功能表与限制）

### 11.2 不必带走 / 不要带走

| 项 | 处理 |
|---|---|
| `Frameworks/Python.xcframework`、`App/Resources/pyhome/` | 不入库，CI 里跑 `scripts/fetch-python.sh` 现取 |
| `.xcodeproj`、`build/`、`*.ipa` | 生成物，gitignore |
| **GitHub PAT**（原在工作区 `.tools/github_token.txt`，仓库外） | **绝不迁移**。到 Codex 侧重新生成 PAT：`repo` scope 必需；想让 API 触发 Actions 再加 `workflow` scope |
| 学校账号/密码/学号/手机号/设备 ID/订单号 | 从未入库；后续也不许入 |
| 工作区根目录其他杂项（他人 PPT、C 实验、`traintime.zip` 等） | 与本项目无关，不要复制 |

### 11.3 原环境里的工具脚本（可移植，均为纯 Python/PowerShell）

在 `<workspace>/.tools/`，不在仓库内。值得带走的：

- `dispatch-ipa.py`、`wait_ipa.py`、`ipa_watch.py`、`check_ipa_code.py`、`check_ipa_strings.py`：轮询 Actions、下载 artifact、核对包内文件
- `check_runs.py`、`ios_log.py`、`ipa_log.py`：拉 CI 日志并过滤
- `start-proxy.ps1`、`git-env.ps1`：拉代理、注入便携 git 环境
- `msg*.txt` + `git commit -F`：中文提交信息经文件传递（避开 Windows 控制台编码）

**建议**：迁移时把上面这些放进仓库 `tools/` 目录（去掉 `github_token.txt` 依赖，改成读环境变量 `GITHUB_TOKEN`），这样它们跟着项目走。

### 11.4 Skills / MCP / 插件的兼容性

| 原环境 | 能否迁移到 Codex | 说明 |
|---|---|---|
| `AGENTS.md` 机制 | ✅ 直接可用 | Codex 原生读取；本文件即为迁移载体 |
| 上下文压缩（billion-context 插件） | ❌ | DSH 专有；Codex 有自己的上下文管理，**不需要也无法迁移** |
| `genui` / `render_ui`（结构化 UI 卡片） | ❌ | DSH 前端专有；Codex 用 Markdown 即可 |
| `office` / `office-docx` / `office-pptx` / `office-xlsx` skills | ❌ 但可替代 | 本项目不需要；如后续要出文档，Codex 侧用 python-docx/openpyxl 即可 |
| `diagnose-windows-sandbox-acl`、`dsh-doc`、`dsh-essential-pack`、`find-redskills` 等 | ❌ | 全是 DSH 平台专用 |
| **MCP 服务器** | 当前项目**没有配置任何 MCP** | 交接不需要处理；若 Codex 侧要接 GitHub MCP，用新 PAT |
| 计划任务/定时器 | 无 | — |

一句话：**这个项目的可迁移资产就是「仓库 + AGENTS.md + HANDOVER.md」**，平台侧的花活都不用带。

---

## 12. 接手后的第一步建议

1. `git log --oneline -20` 看最近做了什么，最后几条都是空闲教室。
2. 读 `AGENTS.md` 第 3 节，先把 `Tests/python/test_urp_bridge.py` 跑通（秒级，无需 Xcode）。
3. 读本文件 §6.1，然后**只做一件事**：把空闲教室的数据接口确定下来。最省事路径是让用户给一次「刷新页面时的 XHR 列表 / HAR」，不要继续猜接口名——之前已经猜了三轮（`queryCodeTeaBuildingList`、`selectionBar`、URL 参数），全部证伪。
4. 拿到接口后：`urp_bridge.py` 里加解析 + `Tests/python` 加断言 + `Tests/Fixtures` 放真实响应，再改 `data/Classroom` 的 Repository，最后 UI 只需换数据源（界面已经按真实页面重做过）。
5. 收尾：`ipa.yml` 触发一次出包，核对 §8 的三条产物指标，把 IPA 给用户装。
