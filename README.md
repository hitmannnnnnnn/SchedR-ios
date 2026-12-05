# SchedR iOS

[SchedR](https://gitee.com/A3238267611/SchedR)（Android，MIT）的 iOS 移植工程。

原项目由梧州职业学院的同学编写，覆盖课表、日程、成绩、统计、电费、洗衣、座位预约等校园日常。
本仓库把它的**数据层与业务逻辑**移植到 Swift，并重做了全部界面。

> **这是一个个人项目，与任何学校官方无关。**
> 它通过学校公开的教务/校园服务页面读写数据，那些接口随时可能变化或关闭。

## 这是什么、不是什么

**是**：一个能在 iPhone 上看课表、看今天上什么课、记录作业、查成绩、看电费和洗衣订单的客户端。
数据全部存在本机（JSON 文件 + Keychain），没有服务器，没有账号上传。

**不是**：刷课、代签、自动提交作业这类工具。这类功能一律不做。

## 现在能用什么

| 模块 | 状态 | 说明 |
|---|---|---|
| 教务登录 / 同步课表 | 🟡 已实现 | URP 协议（天津工业大学 `jwxs.tiangong.edu.cn`），支持图形验证码 |
| 课表（整周网格） | ✅ | 今日高亮、节假日标注、点课看详情、隐藏课程、手动加课、调课/停课 |
| 日程（今日时间轴） | ✅ | 正在上的课、剩余时间、下一节倒计时、今日节次点阵 |
| 上课提醒 | ✅ | 本地通知，按 60 条预算滚排未来 21 天 |
| 桌面小组件 | ✅ | 今日课程 |
| 成绩 / 考试 | ✅ | 页面抓取解析 |
| 学业统计 | ✅ | 类型画像、空闲时间块、作息健康指数、课程坐牢指数 |
| 电费 | ✅ | 余额查询 + 缴费入口 |
| 洗衣 / 饮水 / 洗浴（U净） | 🟡 只读 | 余额、门店、订单可见；**下单/激活不做** |
| 座位预约 | 🟡 只读 | 只列出房间与空闲数；**选座不做** |
| 好友课表 | 🟡 | 用对方账号抓一份课表（需对方账号 + 验证码） |
| 课程笔记 / 作业 | ✅ | 三类笔记 + 到点提醒 |
| 学习通 | 🟡 网页接入 | WKWebView + 定向入口；**不做原生私有协议解析** |
| 备份 / 恢复 | ✅ | 自写 ZIP，支持导入 Android 端生成的压缩包 |
| 考研院校库 | ✅ | 离线数据 + 搜索 |
| 新手引导 | ✅ | 五步 |

图例：✅ 完成 · 🟡 部分完成 · ⬜ 未做

## 诚实的限制

这些是**已知的、写在这里就不装作不存在**的问题：

1. **核心链路没有真机验证。** 教务登录与同步依赖真实账号和图形验证码，
   开发过程中没有可用的测试账号，所以这条主链路只在代码层面对齐上游实现，
   没有一次真实的端到端跑通记录。
2. **U净 / 座位 / 好友课表** 只有只读部分或需要他人账号的功能，未做真机联调。
3. **任何会花钱或占资源的写操作都不做**：洗衣机下单、饮水取水、洗浴激活、座位选座。
   做错了比不做更糟。
4. **没有 UI 自动化测试。** 348 个单元测试覆盖的是纯逻辑（周次、空闲块、加密、
   ZIP、解析器、提醒排期等），界面本身只经过编译验证。
5. **学习通不做原生解析。** 上游那套依赖 `mooc1-api.chaoxing.com` 的私有接口与 HTML 正则，
   服务端一改就失效；且提交作业有副作用。此处只提供网页容器。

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

命令行跑测试：

```bash
xcodebuild test \
  -project SchedR.xcodeproj \
  -scheme SchedR \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

CI（GitHub Actions）会做同样的构建与测试，见 [docs/CI.md](docs/CI.md)。

## 目录结构

```
SchedR-ios/
├── project.yml                 # XcodeGen 工程定义（不手改 .xcodeproj）
├── App/
│   ├── Sources/
│   │   ├── SchedRApp.swift
│   │   ├── RootView.swift      # 引导 / 登录 / 主界面 分支
│   │   ├── Data/               # 模型、存储、网络、解析（纯逻辑，有单测）
│   │   ├── Features/           # SwiftUI 界面
│   │   └── PyBridge/           # C 层桥接（Swift 只见 5 个纯 C 函数）
│   └── Resources/
│       ├── python/             # 上游协议层（原样复用，未改写）
│       └── kaoyan/             # 考研院校/专业数据
├── Shared/                     # App 与 Widget 共用
├── Widget/
├── Tests/                      # 单元测试 + 真实抓包样本
└── docs/
    ├── PORTING-NOTES.md        # 与上游的差异、踩过的坑
    ├── PYTHON-API.md           # Python 契约（34 处调用）
    └── CI.md                   # CI 说明与额度问题
```

## 两个实现细节（改代码前必看）

**1. 工程由 XcodeGen 生成。** 改 `project.yml` 后重新 `xcodegen generate`，不要手改工程文件。

**2. Python 目录必须用 folder 引用。**
`project.yml` 里 `App/Resources/python` 声明为 `type: folder`，
否则 XcodeGen 会把 `.py` 拍平到 bundle 根目录，CPython 的 `PYTHONPATH` 就找不到。

## 部署目标

- iOS **17.0+**
- iOS 26 的 Liquid Glass 只在 `#available` 分支里用，低版本回退 `.ultraThinMaterial`

## 数据与隐私

- 教务密码用 Keychain 里的随机密钥做 AES-GCM 加密后落盘，**密钥不出 Keychain**
- 没有服务器、没有埋点、没有第三方 SDK 上报
- 备份包是本地 ZIP；导入别人设备生成的备份时，密码因密钥不同而解不开（会提示重新登录）
- `Tests/Fixtures/` 下的抓包样本已脱敏（手机号替换为 `13800000000`）

## 授权

MIT，见 [LICENSE](LICENSE)。保留了上游两位作者的版权声明。

原项目：[gitee.com/A3238267611/SchedR](https://gitee.com/A3238267611/SchedR)
