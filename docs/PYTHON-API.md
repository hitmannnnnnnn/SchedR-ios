# Kotlin ↔ Python 契约（PyBridge 必须逐字实现）

从源码提取，共 **34 处** `callAttr`，分布在 4 个 Kotlin 文件。
Swift 侧 `PyBridge` 只要能复刻这张表，Python 层就可以**一行不改**地跑起来。

## 全局约定

| 项 | 约定 |
|---|---|
| 返回值 | 绝大多数是 **JSON 字符串**（Kotlin 侧 `toJava(String::class.java)` 再解析） |
| 二进制返回值 | `fetch_captcha` / `urp_captcha` 返回 `bytes`（验证码 JPEG） |
| 布尔返回值 | `session_alive` 返回 `bool` |
| 无返回值 | `configure` / `reset_session` / `discard_cookies` / `urp_reset` |
| 首个参数 | 多个函数以 `base_url` 打头，Kotlin 经常显式传 `""` 表示「用默认地址」 |
| 异常 | Python 抛 `RuntimeError` → Kotlin `PyException`；`NEED_CAPTCHA` 是约定好的控制流信号 |
| 线程 | Chaquopy 与 CPython 一样受 GIL 限制，**必须走单条串行队列** |

## `schedule_bridge`（5 个）

| 函数 | 参数 | 返回 | 调用处 |
|---|---|---|---|
| `backend_of` | `base_url=""` | `str`：`"urp"` / `"wzzy"` | ScheduleRepository:346, WzzyRepository:69 |
| `fetch_schedule` | `account, password, year:int, term:int, want_term_start:bool, base_url, captcha` | JSON str | ScheduleRepository:90, FriendFetcher:54 |
| `urp_captcha` | `base_url=""` | `bytes` | ScheduleRepository:354 |
| `urp_reset` | `base_url=""` | 无 | ScheduleRepository:362 |
| `urp_diagnose` | `account, password, base_url, captcha` | JSON str | ScheduleRepository:371 |

## `urp_bridge`（13 个）

| 函数 | 参数 | 返回 | 调用处 |
|---|---|---|---|
| `configure` | `cookie_dir:str` | 无 | UrpRepository:105 |
| `heartbeat` | `base_url=""` | JSON str | UrpRepository:136 |
| `restore_session` | `base_url="", probe:bool` | JSON str | UrpRepository:152 |
| `discard_cookies` | `base_url=""` | 无 | UrpRepository:168 |
| `reset_session` | `base_url=""` | 无 | UrpRepository:169, 203 |
| `last_login_log` | — | JSON str | UrpRepository:184 |
| `fetch_captcha` | `base_url=""` | `bytes` | UrpRepository:194 |
| `login` | `base_url, account, password, captcha` | JSON str | UrpRepository:235 |
| `login_auto_json` | `base_url, account, password, maxTry, ...` | JSON str | UrpRepository:318 |
| `ocr_status_json` | — | JSON str | UrpRepository:373 |
| `probe_server_json` | `base_url=""` | JSON str | UrpRepository:480, 586 |
| `server_config_json` | `base_url=""` | JSON str | UrpRepository:506 |
| `fetch_exams` / `fetch_scores` | `base_url=""` | JSON str | UrpRepository:595, 629（**动态函数名**，见下） |

## `wzzy_bridge`（10 个）

| 函数 | 参数 | 返回 | 调用处 |
|---|---|---|---|
| `configure` | `cookie_dir, base_url=""` | 无 | WzzyRepository:106, FriendFetcher:46 |
| `login` | `account, password, base_url=""` | JSON str | WzzyRepository:87, 162 |
| `session_alive` | `base_url=""` | `bool` | WzzyRepository:146 |
| `fetch_schedule` | `account, password, week:int, cookie_dir` | JSON str | WzzyRepository:178 |
| `refresh_and_diff` | `account, password, old_json, cookie_dir` | JSON str | WzzyRepository:200 |
| `diff_schedules` | `old_json, new_json` | JSON str | WzzyRepository:223 |
| `to_course_changes` | `diff_json, detected_at:int=0` | JSON str | WzzyRepository:226 |
| `fetch_scores` | `account, password, xn, xq, mode, base_url` | JSON str | WzzyRepository:262 |
| `fetch_exams` | `account, password, xnxq, kslc, base_url` | JSON str | WzzyRepository:302 |
| `fetch_lesson_changes` | `account, password, xn, xq` | JSON str | WzzyRepository:356 |

---

## 两个必须注意的实现细节

### 1. 动态函数名

`UrpRepository.callPage(func)` 用变量当函数名调用：

```kotlin
private fun callPage(func: String): String? {
    Python.getInstance().getModule("urp_bridge")
        .callAttr(func, "")            // func = "fetch_exams" / "fetch_scores"
        .toJava(String::class.java)
}
```

所以 `PyBridge` 不能只提供固定方法的封装，**必须有一个按名字调用的通用入口**：

```swift
func call(module: String, function: String, args: [Any]) throws -> String
```

### 2. `NEED_CAPTCHA` 是控制流，不是错误

`callPage` 里显式拦截：

```kotlin
if (msg.contains("NEED_CAPTCHA")) null else throw e
```

返回 `null` 让 UI 弹验证码，而不是把「没登录」显示成「没成绩」。
Swift 侧对应：`PyBridgeError.needCaptcha`，调用方用 `catch` 分支处理，不要当崩溃。

---

## Swift 侧接口草案

```swift
enum PyBridgeError: Error {
    case notStarted
    case python(String)        // Python 抛出的异常文案
    case needCaptcha           // 命中 NEED_CAPTCHA
    case badReturn(String)     // 返回值类型不符
}

final class PyBridge {
    static let shared = PyBridge()
    private let queue = DispatchQueue(label: "com.schedr.python")

    /// 必须在首次调用前完成：设置 PYTHONHOME / sys.path 指向 bundle 里的 python 目录
    func start() throws

    func call(module: String, function: String, _ args: Any...) throws -> String
    func callBytes(module: String, function: String, _ args: Any...) throws -> Data
    func callBool(module: String, function: String, _ args: Any...) throws -> Bool
}
```

`callBytes` 对应 `fetch_captcha` / `urp_captcha`，`callBool` 对应 `session_alive`。
其余一律 `call` 走 JSON。
