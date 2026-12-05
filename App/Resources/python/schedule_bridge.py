"""URP 教务系统桥接层（Chaquopy 调用入口）。

本项目已移除正方（zfsoft）后端，只保留 URP / urpSoft：
- 登录：GET /login → GET /img/captcha.jpg → POST /j_spring_security_check
- 课表：POST /student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/curr/callback

对外接口（Kotlin 侧 ScheduleRepository 调用）：
- fetch_schedule(account, password, year, term, want_term_start, base_url, captcha) -> str(JSON)
- backend_of(base_url) -> "urp"
- urp_captcha(base_url) -> bytes
- urp_reset(base_url)
- urp_diagnose(account, password, base_url, captcha) -> str

登录缺验证码时抛 RuntimeError("NEED_CAPTCHA")，由 App 侧取图让用户输入后重试。
"""

import json
import time

import urp_bridge


def _norm_base(base_url: str) -> str:
    base = (base_url or "").strip()
    if not base:
        return ""
    if not base.startswith("http"):
        base = "https://" + base
    return base.rstrip("/")


# 梧州职业学院金智教务的识别特征（IP / 域名 / 路径）
WZZY_MARKS = ("222.217.195.24", "wzzy.edu.cn", "wzzyjw", "14171")


def _is_wzzy(base_url: str) -> bool:
    b = (base_url or "").strip().lower()
    return any(m in b for m in WZZY_MARKS)


def detect_backend(base_url: str = "") -> str:
    """判断后端类型。

    Kotlin 侧 backendOf() 用它决定要不要弹验证码框：
      梧州金智不需要验证码 → "wzzy"
      URP 需要验证码       → "urp"
    """
    return "wzzy" if _is_wzzy(base_url) else "urp"


def fetch_schedule(account: str, password: str, year: int, term: int,
                   want_term_start: bool = False, base_url: str = "",
                   captcha: str = "") -> str:
    """登录并返回归一化课表 JSON。

    URP 的课表接口不带学期参数（永远返回当前学期），year/term 仅用于回填 JSON
    字段，供本地缓存与「第几周」计算使用。
    """
    if not account or not password:
        raise ValueError("账号和密码不能为空")
    # 梧州金智：无验证码，一次登录 + 抓到全学期课表
    if _is_wzzy(base_url):
        import wzzy_bridge
        raw = wzzy_bridge.fetch_schedule(account, password, 0, "")
        data = json.loads(raw)
        data.setdefault("backend", "wzzy")
        data.setdefault("year", int(year))
        data.setdefault("term", int(term))
        data.setdefault("updated_at", int(time.time() * 1000))
        return json.dumps(data, ensure_ascii=False)

    if not captcha:
        raise RuntimeError("NEED_CAPTCHA")

    raw = urp_bridge.fetch_schedule(
        account, password, year, term, want_term_start, base_url, captcha,
    )
    # urp_bridge 已返回 JSON 字符串；这里只补齐后端标识与时间戳，保证 Kotlin
    # 侧解析逻辑（term_start / courses / username）无需分支。
    try:
        data = json.loads(raw) if isinstance(raw, str) else dict(raw or {})
    except (TypeError, ValueError):
        raise RuntimeError("课表数据解析失败")
    if not isinstance(data, dict):
        raise RuntimeError("课表数据解析失败")
    data.setdefault("backend", "urp")
    data.setdefault("year", int(year))
    data.setdefault("term", int(term))
    data.setdefault("updated_at", int(time.time() * 1000))
    data.setdefault("username", account)
    return json.dumps(data, ensure_ascii=False)


# ── 供 App 侧调用的辅助入口 ──────────────────────────────────────────────


def backend_of(base_url: str = "") -> str:
    """给 Kotlin 判断要不要弹验证码框。"""
    return detect_backend(base_url)


def urp_captcha(base_url: str = "") -> bytes:
    """取验证码图片字节（Chaquopy 直接返回 byte[]）。"""
    return urp_bridge.fetch_captcha(base_url)


def urp_reset(base_url: str = ""):
    """用户点了「换一张」时重置会话，避免验证码串会话。"""
    urp_bridge.reset_session(base_url)


def urp_diagnose(account: str, password: str, base_url: str, captcha: str) -> str:
    """字段名核对用：返回原始课表 JSON 片段。"""
    return urp_bridge.diagnose(account, password, base_url, captcha)


# ── 梧州金智专用入口 ─────────────────────────────────────────────────────

def wzzy_fetch(account: str, password: str, week: int = 0,
               cookie_dir: str = "") -> str:
    """梧州课表。week=0 为全学期。"""
    import wzzy_bridge
    return wzzy_bridge.fetch_schedule(account, password, week, cookie_dir)


def wzzy_refresh(account: str, password: str, old_json: str,
                 cookie_dir: str = "") -> str:
    """梧州：刷新 + 与旧快照比对，返回 {schedule, changes, summary, hasChange}"""
    import wzzy_bridge
    return wzzy_bridge.refresh_and_diff(account, password, old_json, cookie_dir)


def wzzy_login(account: str, password: str, cookie_dir: str = "") -> str:
    """梧州登录，返回学生信息 JSON。"""
    import wzzy_bridge
    if cookie_dir:
        wzzy_bridge.configure(cookie_dir)
    return wzzy_bridge.login(account, password)


def wzzy_configure(cookie_dir: str, base_url: str = ""):
    import wzzy_bridge
    wzzy_bridge.configure(cookie_dir, base_url)


def wzzy_alive() -> bool:
    import wzzy_bridge
    return wzzy_bridge.session_alive()
