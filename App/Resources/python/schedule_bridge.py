"""URP 教务系统桥接层（Chaquopy 调用入口）。

本项目只保留 URP（天津工业大学 jwxs.tiangong.edu.cn）一个后端：
- 登录：GET /login → GET /img/captcha.jpg → POST /j_spring_security_check
- 课表：POST /student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/curr/callback

对外接口（Swift 侧 ScheduleRepository 调用）：
- fetch_schedule(account, password, year, term, want_term_start, base_url, captcha) -> str(JSON)
- backend_of(base_url) -> "urp"
- urp_captcha(base_url) -> bytes
- urp_reset(base_url)
- urp_diagnose(account, password, base_url, captcha) -> str

登录缺验证码时抛 RuntimeError("NEED_CAPTCHA")，由 App 侧取图让用户输入后重试。

★ 历史上这里还有一个「梧州职业学院金智（wzzy）」后端分支。
  那个后端是原 App 作者的学校，与本 App（天津工业大学）无关，
  已于 2026-12 整体删除：`wzzy_bridge.py`、`kingo_des.py` 与所有 wzzy_* 入口。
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


def detect_backend(base_url: str = "") -> str:
    """只有 URP 一种后端。

    保留这个函数是为了让 Swift 侧不必改动调用点；
    返回值恒为 "urp"（历史上的 "wzzy" 分支已删除）。
    """
    return "urp"


def fetch_schedule(account: str, password: str, year: int, term: int,
                   want_term_start: bool = False, base_url: str = "",
                   captcha: str = "") -> str:
    """登录并返回归一化课表 JSON。

    URP 的课表接口不带学期参数（永远返回当前学期），year/term 仅用于回填 JSON
    字段，供本地缓存与「第几周」计算使用。
    """
    if not account or not password:
        raise ValueError("账号和密码不能为空")

    if not captcha:
        raise RuntimeError("NEED_CAPTCHA")

    raw = urp_bridge.fetch_schedule(
        account, password, year, term, want_term_start, base_url, captcha,
    )
    # urp_bridge 已返回 JSON 字符串；这里只补齐后端标识与时间戳，
    # 保证 Swift 侧解析逻辑（term_start / courses / username）无需分支。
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
    """给 Swift 判断要不要弹验证码框（现在恒为 "urp"）。"""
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
