# SchedR iOS

SchedR 的 iOS 移植工程。原项目：[Gitee A3238267611/SchedR](https://gitee.com/A3238267611/SchedR)（MIT）。

## 目录结构

```
SchedR-ios/
├── project.yml                 # XcodeGen 工程定义（不手改 .xcodeproj）
├── App/
│   ├── Info.plist
│   ├── Sources/
│   │   ├── SchedRApp.swift
│   │   ├── RootView.swift
│   │   └── Data/
│   │       ├── Models.swift              # 领域模型（对应 Kotlin Models.kt）
│   │       ├── CourseAdjustment.swift    # 调课/停课 + 网格叠加
│   │       ├── TermCalculator.swift      # 学期推断/周次计算
│   │       └── Storage/
│   │           ├── JsonFileStore.swift
│   │           ├── ScheduleCache.swift
│   │           └── CourseAdjustmentStore.swift
│   └── Resources/
│       ├── python/             # 原样搬来的 Python 教务协议层（8 文件，3833 行）
│       └── kaoyan/             # 考研院校/专业/单位数据（515 KB JSON）
├── Widget/
│   ├── Sources/                # WidgetKit 扩展
│   └── Info.plist
├── Tests/
│   ├── SmokeTests.swift
│   └── python/test_urp_bridge.py
├── docs/PORTING-NOTES.md       # 移植决策与差异记录
└── .github/workflows/ios.yml   # CI：macOS runner 编译 + 单测 + Python 离线自测
```

## 本地构建（需要 macOS + Xcode 16+）

```bash
brew install xcodegen
xcodegen generate
open SchedR.xcodeproj
```

命令行：

```bash
xcodebuild -project SchedR.xcodeproj -scheme SchedR \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
```

## 两个必须知道的工程约束

**1. 不提交 `.xcodeproj`。**
`.pbxproj` 是协作冲突黑洞。所有 target、文件、设置都在 `project.yml` 里，
由 `xcodegen generate` 生成。

**2. Python 目录必须用 folder 引用。**
`project.yml` 里 `App/Resources/python` 声明为 `type: folder`，
否则 XcodeGen 会把 8 个 `.py` 拍平到 bundle 根目录，CPython 的 `PYTHONPATH` 就找不到。

## 部署目标

- iOS **17.0+**
- iOS 26 的 Liquid Glass 只在 `#available` 分支里用，低版本回退 `.ultraThinMaterial`

## 当前进度

| 层 | 状态 |
|---|---|
| 工程骨架（XcodeGen + CI） | ✅ CI 已跑通（构建 + 单测 + Python 自测） |
| 领域模型（Codable） | ✅ 13 个结构体，字段与 Kotlin 逐项比对通过 |
| 本地存储（JSON 原子写） | ✅ |
| 学期/周次计算 | ✅ |
| 调课叠加逻辑 | ✅ |
| 设置模型（53 字段） | ✅ |
| 生效课程（周次+调课+隐藏） | ✅ |
| 节假日 / 课程异动 | ✅ |
| Python 契约（34 处调用） | ✅ 见 `docs/PYTHON-API.md` |
| **PyBridge（内嵌 CPython 3.12）** | ✅ **模拟器上跑通，4 个测试通过** |
| UI（94 个界面） | ⬜ |
| Widget / 通知 | ⬜ |

### 内嵌 Python 的验证结论

```
testInterpreterStarts            ✅ CPython 3.12 启动
testStandardLibraryIsImportable  ✅ json/hashlib/ssl/urllib 全部可导入
testCallingAppModule             ✅ schedule_bridge.backend_of("") == "urp"
```

第三条最有价值：它跑通了 `schedule_bridge → urp_bridge → requests(自写) → ssl/urllib`
整条依赖链，说明 3,833 行协议层在 iOS 上不需要任何修改。

详见 [docs/PORTING-NOTES.md](docs/PORTING-NOTES.md)。
