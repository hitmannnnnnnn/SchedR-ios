# 移植笔记

记录从 Android 源码到 iOS 实现过程中，**与原文不一致或需要额外决策**的地方。
每一条都对应源码位置，便于回溯。

---

## 1. 存储层不是数据库

**发现**：`app/build.gradle.kts` 里没有任何 Room 依赖，源码里也搜不到 `@Entity` / `@Dao` / `@Database`。
APK 里出现 `androidx/room` 字符串只是传递依赖。

**实际机制**：

| 数据 | 载体 |
|---|---|
| 课表缓存 | `<filesDir>/schedule_cache.json` + `schedule_terms/{xnm}_{term}.json` |
| 课表调整 | `<filesDir>/course_adjustments.json` |
| 设置 | DataStore Preferences |
| 笔记 | JSON + `files/notes/` 图片 |

**决策**：iOS 侧 1:1 用 `Codable` + 原子写 JSON 文件（`JsonFileStore`），**不引入 SwiftData**。
好处是迁移风险为零，且两端的缓存文件可以互相导入比对。

---

## 2. ATS 与明文 HTTP —— 容易被误判的一点

源码里的端点：

| 端点 | 协议 | 位置 |
|---|---|---|
| `jwxs.tiangong.edu.cn` | **http**（登录页跳转）/ https | `urp_bridge.py:163,340` |
| `222.217.195.24:805` | **http** | `wzzy_bridge.py:45,47` |
| `de2.nodaroo.fun:26020` | **http** | `captcha_ocr.py:42` |
| 学习通 | 混合 | `data/xuexitong` |

**关键区分**：

- **ATS 只管辖 `URLSession` / `NSURLConnection` / `CFNetwork`（含 WKWebView）**
- Python 的 `urllib` 走 BSD socket，**不受 ATS 约束**

所以：只要教务抓取完全留在 Python 里，技术上不放开 ATS 也能跑通。
但 Swift 侧一旦用 `URLSession` 做任何补位请求（天气、更新检查、学习通页面），或
用 `WKWebView` 加载学习通，就会被拦。

**决策**：`Info.plist` 里 `NSAllowsArbitraryLoads = true`，同时在注释里写明原因。
上架时这会被审核问一次，需要能解释「校园内网服务，无 HTTPS 能力」。

**另注**：Python 侧的 TLS 校验本来就是关的（`requests.py:120-122`、`urp_bridge.py:103`），
所以 iOS 内嵌 CPython 时**不需要**为它准备 CA 证书包。

---

## 3. `applyAdjustments` 的上游行为与注释不符

`CourseAdjustment.kt` 的 KDoc 写的是「先按周过滤出这一周本来就该上的课」，
但实现里 `if (!c.coversWeek(week))` 分支仍然把课程原样追加：

```kotlin
if (!c.coversWeek(week)) {
    result += ScheduleSlot(c)   // ← 没有过滤
    return@forEach
}
```

也就是说过滤责任在调用方。

**决策**：Swift 版 `applyAdjustments` **保持逐行一致，不擅自修正**。
理由：修了会和 Android 行为分叉，而两端的调课规则数据是共享的。
如果确认是 bug，应当先改上游，再同步两边。

---

## 4. 学期先后顺序

`TermSpec.rank = xnm * 3 + term`，用于「哪个学期更新」。
注意 `xnm` 是学年起始年（2025 表示 2025-2026 学年），所以 2026 年第 1 学期的 rank
（2026*3+1）大于 2025 年第 2 学期（2025*3+2），符合直觉。

`selectableTerms` 只生成 term 1/2，不生成短学期 3，但 `defaultTermStart` 和
`autoTerm` 都处理了 3 —— 属于历史遗留，原样保留。

---

## 5. Python 契约面（移植时必须逐个对齐）

Kotlin 侧共约 30 处 `callAttr`，分布在 4 个文件：

| 文件 | 调用次数 | 模块 |
|---|---|---|
| `UrpRepository.kt` | 11 | `urp_bridge` |
| `WzzyRepository.kt` | 11 | `wzzy_bridge` / `schedule_bridge` |
| `ScheduleRepository.kt` | 6 | `schedule_bridge` |
| `FriendFetcher.kt` | 2 | `wzzy_bridge` / `schedule_bridge` |

**统一约定**：
- 参数全是 `String` / `Boolean` / `Int` / 空串占位（第一个参数常是 `""`）
- 返回值**一律是 JSON 字符串**，只有 `urp_captcha` / `fetch_captcha` 返回 `bytes`
- 异常通过 `PyException` 抛出，`NEED_CAPTCHA` 是约定好的控制流信号

Swift 侧 `PyBridge.call(module:function:args:) -> String` 就按这个约定实现，
返回 `Data` 的另外给一个 `callBytes`。

---

## 6. 尚未验证、必须在 Mac 上确认的项

- [ ] CPython 3.12 xcframework 能否正常 `Py_Initialize` 并通过 ATS 无关的裸 socket 访问 http 端点
- [ ] `http.cookiejar.MozillaCookieJar` 在 iOS 沙箱里的落盘权限
- [ ] 教务系统的 TLS 指纹是否接受 CPython 自带的 OpenSSL（Android 侧已验证可行，iOS 侧同源应一致）
- [ ] XcodeGen 生成的 widget extension 配置是否正确（`NSExtensionPointIdentifier`）
- [ ] App Group 容器在真机上的读写权限（模拟器上 `containerURL` 行为与真机不同）
