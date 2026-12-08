# HANDOVER.md

给接手者的完整交接说明。配套文件：`AGENTS.md`（长期开发指令）。本文件只写**背景、决策、进度、坑**，不写凭据。

生成时间：2026-12-07 ｜ 仓库 HEAD：`469db40` ｜ 提交数：214 ｜ 分支：`main`

## Codex 接管补记

- 接管基线为 `main` 的 `cc4feef`（215 个提交），与 GitHub 公开分支一致。相对 `469db40` 仅新增两份交接文档。Windows Python 3.12.10 离线自测通过，Swift 编译和模拟器测试沿用同一代码的 Actions run `47793224084`，两个任务均成功。
- IPA run `47793256118` 成功，匿名下载产物返回 HTTP 401，包内文件尚未实测。现行 `ipa.yml` 在归档后剔除 `lib-dynload-sim`，因此两套扩展目录应在打包前分别检查，最终真机 IPA 应检查模拟器目录缺失、模拟器 `.so` 为 0、真机 `.so` 至少 60，并比对桥接文件。当前工作流在打包前只要求至少 10 个真机模块，尚未达到交付验收门槛。
- 已收到真实 HAR，新的协议证据和回归结果见 §6.1。旧版“数据仅走 XHR”的判断已被真实响应修正。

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

### 6.1 空闲教室查询

#### 自选日期重新调查与勾选节次（本轮）

用户授权已登录浏览器操作，明确取消加载条。2026-12-08通过网站实际操作及Network导出获得新证据：必须明确提交学期executiveEducationPlanNumber=2026-2027-1-1，不能沿用空学期。第15周周三第二公共教学楼：第一节30间、第三节25间、第一至第三节组合11间；A109详情wsSection包含3_15_3、3_15_4且不含3_15_1，与单节结果相符。第16周同组合21间，西区整校区同组合175间，四页50/50/50/25且身份无重复。上述均为真实网络响应，旧空学期抓包仍不能证明有效，不恢复旧逐节分页路径。

新出口使用periods逗号分隔勾选节次与明确term，同一天多节次一次wSection请求（如3/1,3/2,3/3），按网页支持pageSize=50完整分页；任一页失败、总数变化、身份重复或校区不一致整次失败。自选结果直接采用响应中的校区/楼栋/教室标识，无需静态归属推断；继续排除虚拟100/200，保留运动场及0座隐藏。Swift按日期自动选学期、计算教学周，并校验学期存在及周次位于网页范围；没有可用学期/周次明确失败。勾选第一节至第十节，完成后一次提交；自选至少一节，组合语义为所选节次同时空闲，未查节次不作为占用结论。今天/明后天使用已有综合响应本地取交集，切楼不联网。自选一小时缓存额外隔离学期和节次组合，失败不缓存。首次自选有1个配置GET及若干分页POST，不能承诺没有网络等待。

抓包原文件仅在忽略的build目录；脱敏表单、11条请求响应及A109占用标识合并进既有被忽略的classroom_catalog_ui.json，再按既有AES-GCM方案加密；目录内容未变，密钥随密文更新。真实回放检查11间交集、西区175条剔除7条虚拟楼后168间，分页故障及非法条件拒绝，Python通过；Swift与新IPA待CI。

#### 一小时缓存、楼栋内去重与移除虚拟楼栋

用户要求成功查询缓存1小时，切换校区/日期或重进页面时复用；同名在各自楼栋各留一条，0座不显示，虚拟100/200删除。新增ClassroomQueryCache，使用JsonFileStore原子写入本机JSON，按学校、账号、校区、绝对日期及条件的SHA-256键隔离，不将账号明文写入缓存键。成功且有节次才缓存；读取不续期，3600秒边界失效、时钟回退失效、下拉强制刷新、登录成功强制重新获取。当前页面过期后由30秒时钟触发刷新。提示显示采集时间和缓存1小时，数据不是实时承诺；不以缓存掩盖查询失败或空节次。

重新核查结果不完整：旧逻辑仍排除同楼同名同容量重复与0/null容量差异。现按楼栋+名称+容量合并，0与缺失容量都按未知处理且不显示座位数；各楼栋同名记录仍保留，跨楼同容量归属不明的原始空闲记录单独显示“归属待确认”，不能给两栋同时补空闲。用户明确保留运动场。按真实楼号01|100与02|200从分类和本地综合结果排除虚拟楼栋，原始加密目录作为证据未更改。西区真实后天综合回放保留2192条（2262减虚拟楼70条），含120条运动场归属待确认。Python自测通过。新增缓存持久化、边界过期、手动强刷、账号校区日期隔离、失败/无节次不缓存及回拨时钟测试，CI已通过。


最新验收：业务提交276abda，验证分支ci/classroom-cache-276abda的85993ae仅更换两个Runner标签，应用和测试源码一致。iOS run 48032415256成功，750项测试、3跳过、0失败，Python自测通过；IPA run 48032415189成功。包在build/verified-hour-cache，完整版10465788字节，无小组件版10436128字节。两包urp_bridge.py为141577字节，SHA-256为71c617f1c552c8dd1f4205bbe81ef6b59888f96fb7e101bb870df0908154ed2a；桥接源码与提交、81799字节目录与本地原始目录逐字节一致。真机扩展各66、模拟器0、模拟器目录缺失，无小组件版无PlugIns。一小时持久缓存、下拉强刷、同楼去重、跨楼保留、0座隐藏及虚拟楼排除待真机验收。私有目录密文及Actions密钥未变。当前可用代理为127.0.0.1:12334，原7898已不可用。


#### 默认楼栋、容量区分及验证码登录入口

用户要求移除不限类别，默认编号第一栋；跨楼容量不同按容量区分；运动场不移除；需要登录时先提示验证码，成功后再进入查询。现选择器删除不限，目录加载或校区变化时选择编号自然排序第一栋；日期变化保留有效已选楼栋，数据过滤不再用空值表示全部。

目录匹配改为校区+名称+容量唯一匹配，避免原先按名称整体排除导致跨楼容量不同也丢失；Swift教室身份同步含容量，防止同楼同名容量不同合并节次。同名同容量运动场记录保留为“场地归属待确认”，单独按服务端节次列出，不强行归到任何运动场楼栋，也不冒充已确认的单间教室。其他同名同容量仍无依据，继续提示不完整。西区真实后天回放保留2262条记录，其中120条场地记录归属待确认；117按160/120容量分别匹配真实楼栋。未改目录密文和解密密钥。

查询遇NEED_CAPTCHA后整页切换登录提示，按钮确认后用保存凭据、重置验证码会话并显示既有验证码输入页；验证码提交后仍留在提示页，只有sessionRevision同步成功递增才解锁并自动查询。取消验证码或登录失败允许重试。成绩/考试等调用默认沿用原登录方式。新增默认选择/切校区及容量身份单测，Python真实回放通过，待CI和真机验收。


#### 私有目录加密交付

业务提交 `ce210fb` 已推送main，验证分支 `ci/classroom-local-ce210fb` 的 `d51a7c9` 仅更换两个Runner标签，应用及测试源码一致。iOS run `47997830067`、IPA run `47997830102` 均成功，745项测试、3项跳过、0失败，Python全套通过。三个可信job解密步骤均成功；模拟PR无密钥时仅私有目录检查明确跳过，普通协议检查继续通过。

包在 `build/verified-local-filter/`，完整版10,434,059字节，无小组件版10,404,399字节。两包urp_bridge.py为140,246字节，SHA-256 `7a9cc9cbede3d49ffeee7058c0043c0eab10a0e5c8eb1a43b3bcd3d9d9662b05`；catalog为81,799字节，SHA-256 `faac3e26c0b84a6a008bf78bf2b92e5979c6fcfb64bd4f5ab8a80ae47f1b20ab`，Python代码与提交、目录与本地原始文件均逐字节一致。真机扩展各66个、模拟器扩展0个、模拟器目录缺失，无小组件版无PlugIns。IPA未包含原始UI采集文件和密文管理文件；公开Git只跟踪密文，不跟踪两份目录明文。切楼不联网、首次综合查询仍有网络等待，待用户真机验收。


用户明确不希望目录明文出现在公开源代码中，并授权加密资源入库、密钥放Actions Secret、CI临时解密再打包。私有目录与UI分页原始归属记录均未提交过。现在二者统一压缩、使用AES-256-GCM加密到 `private/classroom-catalog.enc`（21766字节），带版本AAD、随机nonce及认证tag。`scripts/classroom-catalog.ps1` 使用PowerShell/.NET内置密码库，应用及CI未新增第三方依赖；本地管理端仅临时使用PyNaCl调用GitHub标准密钥封装API，不入库不打包。密钥仅内存生成，通过GitHub公钥密封上传至 `CLASSROOM_CATALOG_KEY` Secret（HTTP201），从未打印或写文件。

CI仅可信push/手动运行解密，PR不读取Secret。Python普通协议检查始终跑，PR没有目录时明确打印私有目录检查跳过；可信构建缺密钥或认证失败直接失败。正确密钥逐字节还原、错误密钥及密文篡改拒绝均本地通过。明文输出JSON两条路径已gitignore，CI日志不输出目录载荷，密钥不写入IPA。IPA仍含可提取的离线目录，此限制已告知且用户接受。后续需要更新目录时应重新生成密钥、同步Secret与密文，不能从GitHub取回密钥明文。


#### 已授权浏览器采集与本地楼栋筛选

用户已登录并明确授权操作教务网页。经Windows UI读取自定义查询表格，第24周条件下东区496条（10页，每页50，末页46）、西区265条（6页，末页15）；逐页校验范围连续及总数一致，本地保存在被gitignore的 `Tests/Fixtures/classroom_catalog_ui.json`（公开仓库只存密文），只含校区/楼栋/教室/类型/容量和页范围，不含账号、导航、Cookie。归属数据不是空闲状态。未选周次时东区157、西区72，不能把该子集当全目录。

生成内置 `App/Resources/python/classroom_catalog.json`（761条、东17栋西13栋），楼栋编号取此前真实楼栋JSON，按校区与真实楼名对齐。此批数据覆盖既有真实综合样本全部名称：东462/462、西258/258；不能据此保证覆盖未来新增教室。东20个、西7个重名名称，使用严格唯一名称及容量匹配；重名、未知、容量变化排除并提示结果不完整，禁止按前缀猜楼栋或给各同名教室共同标空闲。

App查询改为整校区数据，返回后带静态归属，Swift选楼仅本地过滤，楼栋选择移出reloadKey，不再触发网络。Python新增local_filter参数默认false以保留严格单楼接口，App传true强制整校区；楼栋列表使用内置数据，不再联网拉列表。今天正常1个POST；明后天正常POST初始化+GET日期2请求，仍不能省掉服务端必需的校区初始化。实时节次完全来自本次网络响应，未将目录中的其他教室补入空闲表。缓存仅为本页当前校区日期结果，切换日期/校区或登录版本变化重新查询。

Python实际桥接JSON回放通过，西区真实后天综合结果保留2122条逐节记录，查询2请求；合成未知、重名与容量变更回归均拒绝归属。未保存登录凭据，未操作其他业务。网页留在自定义查询东区第24周末页。待CI及真机验证。


#### 用户提出内置教室归属表、本地筛选楼栋

用户希望内置静态教室→楼栋表，查询整校区实时空闲结果后本地切楼，不再每次选楼访问教务。方向可减少切楼请求，首次整校区下载仍需网络，不能承诺首次查询加快。重新扫描现有HAR的真实search记录，共15条唯一教室身份，全部东区；只出现第1页，服务端总数有232/496，不能称完整目录。旧机械楼空闲片段46个唯一名称，西区经济楼片段8个，也只是当时空闲子集，不能当作全楼目录。真实东区明天整校区片段462个唯一名称、20个同节重名；西区后天258个唯一名称、7个同节重名。即使目录完整，综合结果缺少楼栋标识时同名记录仍不能可靠分配，必须单楼查询核验或标记无法区分，禁止给所有同名教室共同标空闲。

待取得完整真实教室目录（校区、楼栋编号/名称、教室编号/名称，最好含容量）后再实现静态映射与校区/日期查询缓存。现阶段未修改业务代码，没有把部分抓包补成完整目录。


#### 查询积压与界面卡顿优化

业务提交 `acc3396`、`595f7a5` 已推送main，首轮Swift变量重名编译失败已修正。最终验证分支 `ci/classroom-perf-595f7a5` 的 `7960e5d` 仅改两个Runner标签，应用和测试源码与main一致。iOS run `47989997031` 成功，745项测试、3项跳过、0失败，包含新增取消等待者的门禁测试；Python自测通过。IPA run `47989997034` 成功。包在 `build/verified-performance/`，完整版10,427,221字节，无小组件版10,397,561字节。两包Python源码与提交逐字节一致，各66个真机扩展、0模拟器扩展，模拟器目录缺失，无小组件版无PlugIns。此次未改Python协议与数据，等待真机验证交互速度及失败响应。已向用户请求粘贴失败页“复制原始响应（排障）”，尚无回复，不能断言完全查不了的原因只有请求积压。


用户反馈新版查询完全不可用、很卡。代码确认SwiftUI取消task不会取消其等待的detached同步Python调用，快速切换条件会将多个旧请求送入PyBridge串行队列。新增ClassroomQueryGate单次执行门禁：执行中请求保留，等待者取消即退出，不进入Python；连续条件变更先防抖250毫秒。未尝试并行操作有状态教务会话。页面改为查询后台任务内只汇总排序一次roomRows/buildingOptions，前台复用缓存，避免每次时钟/搜索/界面重算重复汇总。新增异步测试检查在途操作、取消等待者及最新操作的执行数量。

真实样本本地解析计时：3077546字符的东区明天片段约0.162秒；60220字符的西区楼栋后天片段约0.0035秒。此数字仅为Windows离线解析，不是iPhone或实际网络耗时。未拿到本次失败原始响应，不能宣称学校网络/服务端故障已修复。Python自测通过，Swift和真机交互待验证。


#### 具体楼栋新证据（xiaftomo111.har）

业务提交 `ad9b8d8` 已推送main；验证分支 `ci/classroom-building-ad9b8d8` 的 `9ea86dc` 仅更换两个Runner标签，应用及测试源码一致。iOS run `47986398908` 成功，744项测试、3项跳过、0失败，Python自测通过；IPA run `47986399064` 成功。最终包 `build/verified-building/`：完整版10,425,338字节，无小组件版10,395,678字节。两包urp_bridge.py为138,192字节，SHA-256 `ce498a698a0159da9421f0f11dfdb58e5ce4d1bc33bb7851894f63908783b481`，与提交源码逐字节一致；requests.py同样一致。两包真机扩展各66个、模拟器扩展0个、模拟器目录缺失，无小组件包无PlugIns。待用户真机验收楼栋选择。


共937条请求。第869条POST今天页 `position=01_54&xqm=西区` 返回 `xqh=01,jxlh=54`。第903条GET后天页HTTP200、122181字符，SHA-256 `eb126bebb6d60101ad537d493ff4576b5f0b1b0cb6530499dc62ae0853068585`，仍返回同一校区楼号。真实楼栋列表54为经济学院楼，1–10节各8条共80条，包含3C402-403、3C302等；不限楼栋同期2262条，证实服务端保留所选楼栋并缩小结果。提取两份脱敏函数片段至 `classroom_west_building_empty.html.gz`、`classroom_after_west_building.html.gz`。

接入方式统一为POST选校区楼栋→GET明天/后天→加载所选校区楼栋列表，常规3请求，初始化与日期响应均严格校验xqh/jxlh。只在校验通过后为教室附楼栋身份，错楼号/不限楼栋响应报错。删除已证伪的逐节自选分页整日查询及对应合成测试；自选仍暂停。未来选楼不再依赖教学周，界面删除该场景的周次说明。真实回放验证西区经济学院楼后天80条；明天及东区为明确标注的路由合成检查，实际占用待真机验收，不称为真实抓包验证。


#### 具体楼栋接入的证据缺口

用户要求接入具体楼栋后，已重新遍历当前6份HAR。明后天成功HTML的 `jxlh` 均为空，西区POST仅见 `position=01_n`；仅旧东区今天抓包有 `02_03`，没有明后天具体楼栋成功响应。不能据今天参数直接放行未来楼栋。xiaftomo.har后天页的 `goDetail(p,xqm)` 仍POST今天地址；另外脚本 `showFreeClassrooms()` 声明GET `/student/teachingResources/freeClassroom/today/` 加所选节次、参数 `dayplus:2`，成功回调读取 `spareroomObjList` 和 `acmcBuildingName`，但现有HAR没有该请求的实际响应，也未找到该函数调用入口。这是脚本线索，不能称为已验证接口。待补充网站选择具体楼栋后进入明天/后天的HAR，再校验是否保持楼号、响应是否真筛选。此次只调查，未改业务代码；Python自测通过。


#### 西区后天新增证据（xiaftomo.har）

业务提交 `7b3af28` 已推送main。验证分支 `ci/west-after-7b3af28` 的 `78cc64a` 仅修改两处Runner标签，应用与测试源码一致。iOS run `47883224049` 成功，744项测试、3项跳过、0失败，Python自测通过。IPA run `47883223949` 成功。最终包在 `build/verified-west-after/`，完整版10,426,211字节，无小组件版10,396,551字节。两包 `urp_bridge.py` 141,968字节，SHA-256 `c554d39690abe075213afa75cec7702278baebbb87116ba8635de9e400540ecf`，与提交源码逐字节一致，requests.py同样一致。两包各66个真机扩展、0模拟器扩展、模拟器目录缺失，无小组件版无PlugIns。待用户真机验收西区→后天→不限教学楼。


新HAR共834条请求，含此前明天记录。第696条POST今天页选择西区 `position=01_n&xqm=西区`；第765/799条GET `/student/teachingResources/freeClassroomQuery/afTomrrowDate` 均HTTP200、1,648,187字符，完整响应SHA-256 `9fba62e7ca21e1b917e290d0b79d7207586a0f72550edead0ef1bc7cc440c5aa`。返回隐藏字段 `xqh=01`、`jxlh` 空，1–10节记录数依次205、205、191、191、254、254、225、225、256、256，总2262条。原文中有7个同名名称歧义，沿用安全排除后保留2122条逐节记录，并提示结果不完整。仅保存无会话与个人导航的渲染函数片段到 `classroom_after_west.html.gz`。

已放行西区后天不限楼栋，沿用POST初始化校区→GET对应日期→加载西区楼栋的3请求路径，校验响应校区和楼号。新增实际JSON出口回放、完整节次计数、错校区及HTTP失败检查。自选、未来具体楼栋仍暂停。原HAR中状态0请求无有效响应，不作为500证据。尚未用真机核对实际占用。


#### 西区明天新增证据（xitomo.har）

业务提交 `012af07`、`dfd8e68` 已推送main。最终验证分支 `ci/west-tomorrow-dfd8e68` 的 `4e91393` 仅调整两个Runner标签，应用和测试源码一致。iOS run `47877981458` 成功，744项测试、3项跳过、0失败，Python自测通过；IPA run `47877981203` 成功。最新包在 `build/verified-west-tomorrow/`，完整版10,426,214字节，无小组件版10,396,554字节。两包 `urp_bridge.py` 142,124字节，SHA-256 `df4c69bc4a006cf18e621a022c2505eb0a95c484d05d23ee26bed4ed47cb973c`，与提交逐字节一致，requests.py同样核对通过。两包真机扩展各66个，模拟器扩展0个，模拟器目录缺失，无小组件版无PlugIns。待真机验收西区→明天→不限教学楼。旧验证分支012af07的任务已取消，不能交付该中间版本。


额外发现每节有7个重名名称（包括117及部分运动场地），每节14条涉及歧义的记录。未来不限楼栋HTML没有楼栋身份，现从所有节次排除已发现的歧义名称，明确标注结果不完整，西区明天保留1999条逐节记录。解析原始诊断仍计2139条。不得给同名教室猜楼栋，也不能据排除已知歧义推断剩余记录已与实际占用逐一核实。


共449条请求。第345条POST今天页 `position=01_n&xqm=西区` 成功，第380、414条GET `/student/teachingResources/freeClassroomQuery/tomrrowDate` 均HTTP200、1,563,106字符，完整响应SHA-256均为 `bec62ac0391789f399dcb0469a8cbd37ab42621f2afe794ef045963cd497deb7`。隐藏字段 `xqh=01`、`jxlh` 为空；1–10节记录数依次205、205、179、179、202、201、233、233、251、251，总2139条，属于逐节记录，不能称2139间独立教室。列表真实返回13个西区楼栋。此前3条明天请求状态为0且无内容，不据此推断服务端500。

已按真实顺序为后续日期查询主动初始化所选校区，再GET日期页，并验证初始化和日期页的校区/楼号，避免沿用上一次会话校区。公开JSON出口仅新增放行西区明天不限楼栋，仍禁止自选、未来具体楼栋和西区后天。读取共3个请求（初始化、日期页、楼栋列表），不走逐节分页。真实渲染函数和校区字段脱敏提取至 `classroom_tomorrow_west.html.gz`，真实楼栋列表至 `classroom_buildings_west.json`，未保存原始HAR、Cookie或个人导航。离线测试验证完整逐节数、实际桥接出口、请求顺序和错校区拒绝。此证据支持按网站结果展示西区明天，尚不能证明网站与实际教室占用始终一致；尚无具体楼栋/自选有效筛选证据。


#### 最新交付状态（2026-12-08）

业务提交 `05b60cf`（包含安全修复 `7096864`）。本次仅交付已验证的界面与安全修复，真实空闲筛选尚未修复，不得将下方历史实现描述当作当前有效能力。自选及后续日期选楼已在公开JSON出口暂停，消除原逐节分页慢查询和未经验证的空闲标记。今天节次为空与真实网站响应一致，不能承诺服务端已恢复。西区今天查询入口已增加，真实西区数据仍待有效响应验证。

验证分支 `ci/classroom-campus-05b60cf` 的 `9f87788` 仅将两个工作流Runner改为Intel，应用与测试源码与业务提交一致。iOS run `47872699254` 成功，744项测试、3项跳过、0失败，Python自测通过；IPA run `47872699235` 成功。包在 `build/verified-campus-safety/`，完整版10,425,793字节，无小组件版10,396,133字节。两包 `urp_bridge.py` 为140,399字节，SHA-256 `a841c39524008ad82106bd835455b90666b2792f769d318439c8a068d9bc7e1b`，与提交源码逐字节一致，`requests.py` 同样一致。真机扩展各66个，模拟器扩展0个，模拟器目录已剔除，无小组件版没有PlugIns。

下一步需要网站中已知有课的西区教室“查看”详情HAR，以真实占用信息核对空闲语义。当前无有效教务登录凭据，无法自行补抓；不猜测后续XHR，不用合成响应证明真实空闲。

#### 本轮排查依据与历史记录

本轮验收包增加明确的东区/西区选择。西区今天的不限查询发送 `position=01_n&xqm=西区`，仍校验响应校区，西区楼栋列表由真实接口加载。校区传输仅用明确标注的合成西区响应测试，真实西区空闲状态仍需抓包核实。自选及后续日期选楼继续暂停，防止未验证筛选导致误报。

2026-12-08真机反馈：查询慢，实际有课教室被标为空闲，午夜今天仍无节次。重新比较 `ziding.har` 的72/73/74/75响应，改变星期/节次和周次后JSON内容SHA-256完全相同，均为 `17fc9b91e88cc5efc250fbda45fff4daf12e9833e497a73818b2ffbcf2e9828a`。此前只验证了响应结构与分页，不能据此证明筛选生效。当前公开JSON出口暂停自选及后续日期选楼结果，避免继续把这类记录解释为空闲。待真实有效筛选抓包后再恢复。现有HAR没有西区查询记录。

新 `today.har` 共35条请求。今天页GET返回HTTP200、58,255字符，脚本 `sec=0`、`esec=10`、节次行0个。渲染函数与已保存的真实空页面样本归一化换行后完全相同，解析结果 recognized=true、sections=[]，网站本次确实没有提供节次数据。此处解析结果与响应一致，服务端未返回节次的内部原因仍未知。6个Python模块语法解析及离线自测通过。

本地UI仅删除教室状态格上方重复节次文字，保留数字格及颜色。增加30秒日期时钟及回到前台更新，跨日重新查询。Python自测及新Swift CI已通过，新包证据见本节最新交付状态。仍需当天午夜响应和已知有课教室的正确筛选响应确认服务端行为。

此前业务提交为 `c5e7482`。已完成空闲教室、成绩、考试登录后自动刷新，楼栋选择与教室编号自然排序，以及自选日期自动计算教学周。主分支ARM64任务 `47836698647` 因Runner容量限制未启动。验证分支 `ci/classroom-intel-c5e7482` 的提交 `f3311d7` 仅调整两个工作流的Runner标签，应用与测试源码和主分支一致。Intel iOS run `47842104616` 编译、Python自测成功，744个测试、3个Keychain环境限制跳过、0失败。IPA run `47842104814` 成功。

此前旧包在 `build/verified-classroom-final/`，完整版10,421,433字节，无小组件版10,391,773字节。两包Python源码均与业务提交逐字节一致，真机扩展各66个、模拟器扩展0个，模拟器目录已剔除，无小组件版无PlugIns。最新交互和楼栋筛选待用户真机验收。明后天选楼会逐节分页读取数据，加载耗时取决于教室数。西区后续日期尚未接通。

当前改动包括三项。空闲教室、成绩、考试页的登录刷新改为监听 `AppModel.sessionRevision`，只在同步成功时递增；原来验证码弹出前 phase 回到 idle 会提前清除等待标记或结束等待轮询。自选去掉教学周输入框，复用 `AppSettings.termStart` 和 `TermCalculator.weekOf` 自动计算所选日期的教学周，推算起始日时标明来源，早于起始日或超出服务端周数时报错。

楼栋清单按真实校区和编号展示，东区抓包共17项，包含中文楼号。今天按POST选择楼栋，自选使用网页序列化表单中的 `teaNum`，并校验返回楼号。明后天HTML只有教室名和容量，没有楼栋字段；选楼后改用自定义查询的真实楼号、周次、星期和节次参数，逐节分页读完1–10节，任一页失败则整次报错。楼栋归属与教室标识直接取返回的 `id`。两个展示模式都按楼栋分组，教室编号逐段自然排序，跨楼栋同号教室保留独立身份。明后天不限楼栋沿用原HTML数据；选楼查询需要额外读取各节次分页，加载耗时取决于教室数。

已收到 `houtian.har` 与 `ziding.har`。后天入口 `GET /student/teachingResources/freeClassroomQuery/afTomrrowDate` 返回第1–10节，共4,411条记录。自选为 `GET /student/teachingResources/freeClassroomQuery/custom` 后 `POST /student/teachingResources/freeClassroomQuery/search`，真实参数为 `weeks=17&executiveEducationPlanNumber=&codeCampusListNumber=02&wSection=3/5&pageNum=1&pageSize=10`。`wSection` 是星期/节次，页面配置当前19教学周、10节。真实样本第1页10条，总数496。

自选保留日期选择，自动匹配教学周，用户选择节次，按日期取得星期；复用网页默认空学期参数。每次只查询并显示一页，保留服务端总数，提供上一页/下一页。后续日期及自选目前为东区数据，楼栋标识作为单独字段传回Swift，由服务端筛选。西区后续日期尚未接通。

真机首次500尚无错误页原文，不能确定服务端内部原因。现在仅遇到首次HTTP500时，按原HAR中已观察到的顺序POST今天页初始化校区，再GET原日期页一次。每次状态、长度和阶段记录在 `diag.page_tries`，再次500仍失败，恢复路径用明确标记的合成响应测试。

此轮功能提交 `93d6bd4`，出包提交 `20522cb`。iOS run `47825555886` 编译、Python自测通过，739个测试、3个跳过、0失败。IPA run `47825555512` 成功。两包在 `build/verified-custom/`，完整版10,406,522字节，无小组件版10,376,862字节。`urp_bridge.py` 为134,727字节，`requests.py` 为7,158字节，均与提交逐字节一致。两包真机扩展各66个、模拟器扩展及模拟器目录0，CI准备阶段两平台扩展各66个。后天、自选分页及首次500恢复待真机验收。

真机诊断已确认明天解析出 10 节、4,400 条记录，随后楼栋请求返回 HTTP 400。根因在本地 `requests.Session.get` 的 `params` 被 `**kwargs` 接收后忽略，`xqh` 未进入 URL。现已在 HTTP 封装拼接查询参数并补低层断言，明天不再加载暂不支持筛选的楼栋列表。今天的楼栋请求失败时保留已解析教室，显示错误并记录每个校区的状态，避免把辅助列表失败当作教室查询整体失败。

该修复提交 `c8e9024`，出包提交 `f63e165`。iOS run `47821097710` 编译、Python 自测成功，738 个测试、3 个跳过、0 失败。IPA run `47821097849` 成功。两包保存于 `build/verified-params/`，完整版 10,396,288 字节，无小组件版 10,366,628 字节。包内 `urp_bridge.py` 为 128,756 字节，`requests.py` 为 7,148 字节，均与提交逐字节一致。每包真机扩展 66 个、模拟器扩展和模拟器目录 0。待真机复测。

新 HAR 已验证 `GET /student/teachingResources/freeClassroomQuery/tomrrowDate`，无查询参数，东区不限教学楼响应含第 1–10 节、4,400 条记录。已接入明天查询，真实函数片段以 gzip 存于 Fixtures，减少体积。明天的楼栋按钮仍 POST 到今天地址，当前明天仅支持东区不限教学楼，界面切换日期清空楼栋选择。

明天查询修复提交 `e6c1b2c`，出包提交 `201d234`。iOS run `47818245216` 编译、Python 自测通过，738 个测试、3 个 Keychain 环境限制跳过、0 失败。IPA run `47818245243` 成功。两包在 `build/verified-tomorrow/`，完整版 10,396,394 字节，无小组件版 10,366,734 字节。包内桥文件均为 127,998 字节，与提交逐字节一致，SHA-256 为 `bfdf8cbfb86159a5fe0754919568637c284a92baff29d3f6c58f5d55236c3b5e`。真机模块各 66 个、模拟器模块及模拟器目录为 0。CI 准备阶段真机和模拟器模块各 66 个。待真机验收。

同一 HAR 的今天响应为 58,255 字符，渲染函数仅含表头、没有节次行。解析器现在区分可识别的空渲染与结构异常，前者显示“教务页面未返回可查询节次”，后者继续报失败。此证据确认当天页面没有节次，尚不能证明服务端清空的具体原因。

用户提供的 HAR 共 69 条请求，2 条 XHR 均为教学楼列表。切换机械学院楼发送 `POST /student/teachingResources/freeClassroom/today`，表单为 `position=02_03&xqm=东区`。不限楼栋为 `position=02_n`，页面隐藏楼号为空。

数据在响应内联 `buildingClassroom()` 的字符串拼接语句中，网页最后写入 `#tbodyFreeClassroom`。旧版 `room_hits=0` 不能证明响应没有教室数据。两个响应都只包含第 10 节，时间为 19:25–20:10，不得补出其他节次。

- 真实片段存于 `Tests/Fixtures/classroom_today_all.html`、`classroom_today_building.html`，仅保留校区、楼号隐藏字段与渲染函数，无会话和个人信息。东区楼栋 JSON 单独保存。
- 全楼栋片段解析出 482 条记录，其中 2 条容量为 null，机械学院楼为 47 条。保留中文实验室名称，未知容量以 null 表示。
- 请求改为真实 POST，核对响应校区与楼号，移除查询链中的参数猜测。解析只读字面量，不执行 JavaScript。结构不匹配报失败。
- 后天与自选已根据新HAR接入。自选按教学周、日期对应星期、单个节次查询，保留服务端分页信息。
- 修复提交 `3c71e26`，出包提交 `f7d2cf6` 已推送。Python 自测通过，6 个模块语法解析通过。iOS run `47813266502` 编译成功，738 个测试、3 个跳过、0 个失败，Python 任务成功。IPA run `47813266581` 成功。
- 两个 IPA 均已下载到忽略目录 `build/verified-ipa/` 并实测。完整版 10,394,468 字节，无小组件版 10,364,808 字节。两包桥文件均为 126,609 字节，与 Git 提交逐字节一致，SHA-256 为 `a6134f68e5655c92eb98ab4aa0e8b659830234a600b0408fa67e8cb541b81354`。本地 CRLF 文件为 129,846 字节，按 LF 归一化后相同。两包真机扩展均 66 个、模拟器扩展 0 个、模拟器目录缺失，无小组件版无 PlugIns。CI 准备阶段记录真机、模拟器扩展各 66 个。待用户真机验收。
- GitHub 新设备授权登录已完成，凭据由 Windows 凭据管理器管理。便携 Git 路径需加入进程 PATH，预先创建 `%TEMP%/system-commandline-sentinel-files` 后 GCM 可用。未读取、迁移旧 PAT。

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

## 12. 后续工作

1. 安装build/verified-hour-cache中新包，验证1小时内切日期/校区和重进页面复用缓存、下拉强刷、默认楼栋、验证码登录后跳转、虚拟楼栋排除及0座隐藏。
2. 跨楼同名同容量仍缺可区分的实时身份，保留归属待确认，不能同时给多个楼栋补空闲；新增或容量变化继续以真实响应核查。
3. 验收新自选日期和第一节至第十节勾选。新路径必须明确学期、一次提交组合并完整分页；旧空学期逐节分页仍禁止恢复。今天无节次时如实报告。
