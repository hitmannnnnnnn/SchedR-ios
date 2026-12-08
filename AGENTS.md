# AGENTS.md

本文件是给 AI 编码代理（Codex / Claude / 其他）的**长期开发指令**。任何一次接手都必须先读完本文件，再读 `HANDOVER.md`（项目背景、历史决策、当前进度）。

- 仓库根目录：本文件所在目录（`SchedR-ios`）
- 语言：所有沟通、注释、提交信息用**中文**；代码标识符用英文
- 用户是产品与验收方，在 Windows 上通过 GitHub Actions 出未签名 IPA，用 Sideloadly 侧载到真机测试

---

## 1. 四条铁律

1. **不编造任何数据。** 解析失败就报失败，不许返回空表当作「没有数据」，不许补默认值让它看起来正常，不许在测试里用假响应冒充真实抓包。真实响应放 `Tests/Fixtures/`，合成数据必须在测试里注明「合成」。
2. **持续自我验证。** 每次改动后自己跑测试、自己看 CI 结论。不许说「应该可以」，只报「已通过」或「失败在 X」。
3. **不要停下来。** 除非遇到真正无法解决的外部阻塞（缺凭据、平台侧限制、需要真机操作），否则连续做完再汇报。
4. **支付/充值类结论必须诚实。** 平台不放行就写明原因和服务端原始 code/message，不许伪造成「成功」或留一个点了没反应的按钮。

## 2. 代码与工程约束

- SwiftUI，iOS 17+，Swift 5.10；**不引入任何第三方依赖**（无 SPM、无 CocoaPods）。
- 工程由 **XcodeGen** 生成：`project.yml` 是唯一事实来源，`.xcodeproj` **不入库**（已 gitignore）。新增源文件不需要改 `project.yml`（按目录自动收集），但新增**资源目录**必须显式加进去，且 `.py` 目录必须用 `type: folder`，否则会被拍平到 bundle 根目录、`PYTHONPATH` 找不到。
- 教务协议解析放在 Python 侧（`App/Resources/python/`），Swift 只做 UI 与数据编排。新增 Python 函数要同时在 `App/Resources/python/schedule_bridge.py` 或 `urp_bridge.py` 里暴露 `*_json()` 出口，并在 `Tests/python/test_urp_bridge.py` 补断言。
- 数据持久化：JSON 文件原子写（`JsonFileStore`）+ Keychain 存密码；不引入数据库。
- 提交粒度：一次提交只做一件事；提交信息格式 `type(scope): 中文说明`，type ∈ `feat|fix|refactor|test|docs|build|diag|perf`。
- 不许 force push `main`；不许改写已推送的提交历史（历史上做过一次用 `git-filter-repo` 清凭据，之后不再做）。

## 3. 每次改动必须跑的验证

```bash
# 1) Python 侧（可在任意平台跑，无需 Xcode）
cd SchedR-ios
PYTHONPATH="$PWD/App/Resources/python" python Tests/python/test_urp_bridge.py
# 末行必须是 ALL PYTHON CHECKS PASSED

# 2) Swift 编译 + 单元测试：本地无 macOS 时靠 CI（push 即触发 .github/workflows/ios.yml）
xcodegen generate
xcodebuild build -project SchedR.xcodeproj -scheme SchedR \
  -destination "platform=iOS Simulator,name=iPhone 16" CODE_SIGNING_ALLOWED=NO
xcodebuild test  -project SchedR.xcodeproj -scheme SchedR \
  -destination "platform=iOS Simulator,name=iPhone 16"
```

- 只改 `.md` / `docs/**` 不会触发 macOS CI（`paths-ignore`），这是刻意的：一次 macOS runner 是 Linux 的 10 倍计费。
- 出包：编辑 `.github/workflows/ipa.yml`（改动自身即触发一次 Unsigned IPA 构建）或在该仓库 Actions 页面手动 Run workflow。**用 API dispatch 需要 token 带 `workflow` scope，当前 token 没有，会 403。**
- 出包后必须核对产物，不能只看 CI 绿灯：
  - 包内 `Payload/SchedR.app/python/urp_bridge.py` 的大小/关键字与你这次的改动一致；
  - `lib-dynload` 里 `*-iphoneos.so` 数量 ≥ 60（当前 66），`*-iphonesimulator.so` 为 0；
  - `lib-dynload-sim` 里 `*-iphonesimulator.so` 有内容，`-iphoneos.so` 为 0。

历史事故提醒：真机报 `No module named 'math'` 就是因为包里混进了模拟器版本的 `.so`。核对这一步不能省。

## 4. 敏感信息规则

- GitHub PAT 只存在于工作区 `.tools/github_token.txt`（在仓库之外，永不入库、永不写进文档/日志/提交信息）。
- 任何账号、密码、学号、手机号、订单号、设备 ID **不得**进入仓库、测试、示例、日志、截图文字说明。
- 需要凭据时向用户索取，用完不落盘。
- 生成的新文档里只能写占位符（如 `<PAT>`、`<学号>`）。

## 5. 这个项目的已知易错点（踩过的坑，别踩第二次）

| 现象 | 原因与做法 |
|---|---|
| `cannot find type 'PythonArgument' in scope` | 它是 `ScheduleRepository` 的嵌套类型，写全 `ScheduleRepository.PythonArgument` |
| 真机 `No module named 'math'` | 用了模拟器 `.so`；见 §3 产物核对 |
| `E:001-proto: syntax error ... unexpected token 404` | 把 404 页面当 JSON 喂给解析器；先判 `body[0] in "[{"` |
| Python 调用参数错位 | 桥用前缀编码：`s:` 字符串、`i:` 整数、`b:` 布尔 |
| PowerShell 打印 GitHub 日志报 `UnicodeEncodeError: 'gbk'` | 脚本开头 `sys.stdout.reconfigure(encoding='utf-8', errors='replace')` |
| 下载 Actions artifact 401 | 302 跳到 blob 存储后不能带 `Authorization` 头，需自定义 redirect handler 去掉 |
| 页面「查不到数据」但浏览器正常 | 先分清「HTML 里没有」还是「解析器没认出来」，用「文本里命中数」这种硬指标说话，别猜 |

## 6. 与用户协作的方式

- 用户会直接给截图、抓包 JSON、curl。**优先用他给的真实数据定字段名**，不要靠猜接口名/字段名。
- 用户要求改界面时：不要问「要不要」，直接按他给的值改；不要把说明性文案堆到界面上（他明确删掉过「常用操作」「（付费）」这类字）。
- 报进展时给结论 + 依据（数字、CI run 号、包内字节数），不要给「应该没问题」。
- 需要用户配合时，一次只给**一个最省事**的操作（例如「Network 里右键那条请求 → 复制响应」），不要给五步流程。

## 7. 当前未完成的主线

见 `HANDOVER.md` 第 6 节。已完成登录后自动刷新、教学周自动推算、教室编号自然排序、跨日刷新及删除状态格上方重复文字，数字格和颜色保留。增加东区/西区选择，西区今天查询入口已接入；xitomo.har、xiaftomo.har 已分别验证西区明天和后天不限楼栋，先POST初始化校区再GET对应日期页，公开出口仅放行该范围。真实HAR证明此前自选筛选参数变化后结果完全相同，因此公开JSON出口暂停自选查询；xiaftomo111.har已验证选具体楼栋后读取后天页，现改用POST选楼→GET对应日期页并严格校验校区和楼号，替代已证伪的逐节自选分页方案，禁止把未验证记录标为空闲；不得因内部结构测试通过而恢复。今天无节次与真实网站响应一致，服务端原因未知。下一步必须取得已知有课教室的真实有效筛选或“查看”详情响应，再修复空闲判断。最新验收包及CI证据见交接文档。
