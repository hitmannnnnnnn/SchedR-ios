"""URP 教务系统适配层（jwxs.tiangong.edu.cn 实测）。

协议（全部基于真实抓包验证）：
  1. GET  /login                     → 拿 tokenValue（隐藏字段）+ 建立会话
  2. GET  /img/captcha.jpg           → 验证码 JPEG（同一会话）
  3. POST /j_spring_security_check   → j_username / j_password / j_captcha / lang=zh / tokenValue
     成功：302 → /index
     验证码错：302 → /login?errorCode=badCaptcha
     密码错：  302 → /login?errorCode=badCredentials
  4. GET  /student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/callback
     → {xkxx:[{课程键:{...}}], dateList:[...], allUnits, jcsjbs, csz, rwbgLists}

密码哈希（页面 onclick 的精确语义，hex_md5 的 ver 参数控制是否加盐）：
  hex_md5(s, ver) = md5(s + (ver == "1.8" ? "" : "{Urp602019}"))
  j_password = hex_md5(hex_md5(pw), "1.8") + "*" + hex_md5(hex_md5(pw, "1.8"), "1.8")
  → 前段 = md5(md5(pw + SALT))，后段 = md5(md5(pw))
  实测（2026-11，用本人学号）可登录成功。

排课字段（timeAndPlaceList 元素）：
  classDay            星期（1-7）
  classSessions       起始节（1-12）
  continuingSession   连堂节数
  classWeek           24 位周次位图字符串，"0011111..." 每位一周
  weekDescription     可读周次 "3-16周"
  campusName          校区
  teachingBuildingName 教学楼
  classroomName       教室
  coureName           课程名（服务端拼写就是 coureName）
  courseTeacher       教师（可能为空，需回落到外层 attendClassTeacher）
"""

import hashlib
import http.cookiejar
import json
import os
import re
import time
from datetime import date as CalendarDate, timedelta
from html.parser import HTMLParser

import requests

try:
    import captcha_ocr as _ocr
except Exception:      # OCR 模块缺失时静默降级，不影响主流程
    _ocr = None

try:
    import ocr_probe as _ocr_probe
except Exception:
    _ocr_probe = None

try:
    import urp_json as _uj
except Exception:
    _uj = None

UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

SALT = "{Urp602019}"

# 进程内会话缓存：key = base_url，用于「取验证码 → 登录」这一段交互
_SESSIONS = {}

# 会话落盘目录：由 Kotlin 侧启动时通过 configure() 注入（通常是 files/urp）。
# 没有它，Chaquopy 解释器一重启就得重新输验证码，后台轮询成绩/考试根本无从谈起；
# 有了它，登录一次后 cookie 常驻磁盘，冷启动直接复活会话。
_COOKIE_DIR = None


def import_probe(modules: str = "json,hashlib,math,ssl,zlib,sqlite3,urllib.request") -> str:
    """逐个 import 扩展模块，返回 "名称=ok" 或 "名称=错误" 的逗号串。

    真机上最容易出问题的地方是 lib-dynload 里放错了架构的 .so
    （* -iphonesimulator.so 而不是 * -iphoneos.so）。
    这个函数让自检页能直接说出「哪个模块起不来、为什么」。
    """
    import importlib
    parts = []
    for raw in modules.split(","):
        name = raw.strip()
        if not name:
            continue
        try:
            importlib.import_module(name)
            parts.append(name + "=ok")
        except Exception as exc:
            detail = str(exc).replace(",", ";")[:80]
            parts.append(name + "=" + type(exc).__name__ + ":" + detail)
    return ",".join(parts)


def platform_info() -> str:
    """给启动自检页用：解释器版本与机器架构。

    侧载重签后如果 Python 起不来，这一行能帮助判断是架构不对（x86_64 / arm64）
    还是根本没加载到解释器。
    """
    import platform
    import sys
    return "%s / %s / %s" % (sys.version.split()[0], platform.machine(), sys.platform)


def configure(cookie_dir: str):
    """注入 cookie 落盘目录。Kotlin 侧传 context.filesDir/urp 这样的一级目录。"""
    global _COOKIE_DIR
    d = (cookie_dir or "").strip()
    if not d:
        return
    try:
        os.makedirs(d, exist_ok=True)
    except Exception:
        return
    _COOKIE_DIR = d


def cookie_dir() -> str:
    return _COOKIE_DIR or ""


def _cookie_path(base: str):
    if not _COOKIE_DIR:
        return None
    return os.path.join(_COOKIE_DIR, "urp_%s.lwp" % _md5(base)[:16])


def _new_session():
    """建一个裸会话（带 URP 需要的默认头与免证书），不请求任何 URL。"""
    sess = requests.Session()
    sess.headers.update({
        "User-Agent": UA,
        "Accept-Language": "zh-CN,zh;q=0.9",
    })
    sess.verify = False
    return sess


def _load_cookies(sess, base: str) -> bool:
    """从磁盘恢复 cookie。返回是否真的恢复了条目。

    ★ 恢复时把 path 一律归一到 /。
    旧版本落盘的 cookie 里，JSESSIONID 的 path 被写成了 /img
    （服务端下发时不带 Path，http.cookiejar 按 RFC 取请求目录）。
    这样的 cookie 在 POST /j_spring_security_check 时不会被带上，
    直接导致「密码正确也登录失败」。这里顺手把历史脏数据修正掉。
    """
    path = _cookie_path(base)
    if not path or not os.path.exists(path):
        return False
    try:
        jar = http.cookiejar.LWPCookieJar(path)
        jar.load(ignore_discard=True, ignore_expires=True)
        if not list(jar):
            return False
        fixed = False
        for c in list(jar):
            if c.path != "/":
                c.path = "/"
                fixed = True
        if fixed:
            # 修过的立刻回写，避免下次又读到错的
            try:
                jar.save(ignore_discard=True, ignore_expires=True)
            except Exception:
                pass
        sess.cookies = jar
        return True
    except Exception:
        return False


def _save_cookies(sess, base: str):
    """把当前 cookie 刷到磁盘。失败静默 —— 落盘只是加速，不影响主流程。"""
    path = _cookie_path(base)
    if not path:
        return
    try:
        jar = sess.cookies
        if not isinstance(jar, http.cookiejar.LWPCookieJar):
            converted = http.cookiejar.LWPCookieJar(path)
            for c in jar:
                converted.set_cookie(c)
            jar = converted
            sess.cookies = jar
        jar.filename = path
        jar.save(ignore_discard=True, ignore_expires=True)
    except Exception:
        pass


def _student_name(data, account: str = "") -> str:
    """从课表响应里取学生姓名。

    ★ 只认响应里**真实存在**的字段，取不到就返回空串 —— 绝不拿学号冒充姓名。
      （之前这里是 `"username": account`，界面上「姓名」就显示成了学号。）

    URP 各版本放的位置不一样，这里按可能性依次尝试；
    取到的值如果等于学号（有些接口把学号填在 xm 里），也视为没取到。
    """
    if not isinstance(data, dict):
        return ""

    values = []
    for key in ("userName", "username", "xm", "studentName", "name"):
        value = data.get(key)
        if isinstance(value, str):
            values.append(value)

    for key in ("xsxx", "student", "user", "studentInfo", "userInfo"):
        sub = data.get(key)
        if isinstance(sub, dict):
            for inner in ("xm", "userName", "name", "studentName", "username"):
                value = sub.get(inner)
                if isinstance(value, str):
                    values.append(value)

    target = (account or "").strip()
    for value in values:
        text = value.strip()
        if not text:
            continue
        if text == target:          # 学号不是姓名
            continue
        if text.isdigit():          # 纯数字一律当成学号/工号，不当姓名
            continue
        return text
    return ""


def _norm_base(base_url: str) -> str:
    base = (base_url or "").strip()
    if not base:
        base = "https://jwxs.tiangong.edu.cn"
    if not base.startswith("http"):
        base = "https://" + base
    return base.rstrip("/")


def _md5(text: str) -> str:
    return hashlib.md5(text.encode("utf-8")).hexdigest()


def _hex_md5(text: str, ver: str = "") -> str:
    """复刻页面 /js/md5/md5.min.js：ver=='1.8' 时不加盐，否则拼 {Urp602019}。"""
    return _md5(text + ("" if ver == "1.8" else SALT))


def _password_candidates(raw: str):
    """生成 j_password。

    ★ 只返回一个候选。
    URP 的验证码是「一次性」的：每 POST 一次 /j_spring_security_check，
    服务端就把这张验证码作废。以前这里返回 5 个候选轮着试，
    等于拿同一张验证码连续提交 5 次，后 4 次必然被拒；
    而 App 侧看到失败就用同一张图重试，永远成功不了。

    实测第一项（md5(md5(pw + SALT)) * md5(md5(pw))）就是正确形式，
    其余四种是历史遗留的猜测，从来没有命中过。
    """
    inner_salted = _hex_md5(raw)                    # md5(pw + SALT)
    front = _hex_md5(inner_salted, "1.8")           # md5(md5(pw + SALT))
    inner_plain = _hex_md5(raw, "1.8")              # md5(pw)
    back = _hex_md5(inner_plain, "1.8")             # md5(md5(pw))
    return [front + "*" + back]


# ── 会话与验证码 ─────────────────────────────────────────────────────────


def _session(base_url: str):
    base = _norm_base(base_url)
    sess = _new_session()
    sess.headers["Referer"] = base + "/login"
    # 先访问登录页：拿 tokenValue 并建立 JSESSIONID
    resp = sess.get(base + "/login", timeout=25, allow_redirects=True)
    token = ""
    m = re.search(r'id="tokenValue"[^>]*value="([^"]*)"', resp.text or "")
    if m:
        token = m.group(1)
    _SESSIONS[base] = {"session": sess, "token": token}
    return sess, token


def restore_session(base_url: str = "", probe: bool = True):
    """尝试从磁盘复活上次的登录会话。

    返回 dict：
      {"alive": bool, "restored": bool, "reason": str}
    alive=true 表示当前 cookie 真能拿到受保护页面，可以直接开始抓数据。
    """
    base = _norm_base(base_url)
    entry = _SESSIONS.get(base)
    if entry and _login_ok(entry["session"], base):
        return {"alive": True, "restored": False, "reason": "内存会话有效"}

    sess = _new_session()
    if not _load_cookies(sess, base):
        return {"alive": False, "restored": False, "reason": "无本地登录凭据"}
    if not probe:
        _SESSIONS[base] = {"session": sess, "token": ""}
        return {"alive": True, "restored": True, "reason": "已恢复（未校验）"}
    if _login_ok(sess, base):
        _SESSIONS[base] = {"session": sess, "token": ""}
        return {"alive": True, "restored": True, "reason": "本地会话有效"}

    # ★ 探测失败**不再直接删 cookie**。
    #
    #   原写法一失败就 discard_cookies()，问题是：
    #     · 探测失败可能是网络抖动、教务临时 502、超时，
    #       这些情况下 cookie 其实还是好的；
    #     · 一旦删掉，下次就必须重新登录 → 又要过图形验证码；
    #     · 配合心跳任务，这种"一次抖动就自毁"会让续期机制形同虚设。
    #
    #   现在保留 cookie，只报告失效；是否真的重新登录由上层决定
    #   （用户在界面上点"重新登录"，或多次心跳连续失败后）。
    return {"alive": False, "restored": False, "reason": "本地会话已过期"}


def session_alive(base_url: str = "") -> bool:
    return bool(restore_session(base_url).get("alive"))


def heartbeat(base_url: str = ""):
    """给现有会话续命。

    ★ 为什么要这个：URP 是 Spring Security 的老式系统，session 按
      「最后一次访问 + 超时时间」算过期，不是绝对过期。只要在超时前
      碰它一下，lastAccessTime 就会刷新，会话就能一直活着。

      这比"过期后重新登录"划算得多 —— 重新登录要过图形验证码，
      而验证码是一次性的，程序自己认不出来。

    实现：复用 _login_ok 那条课表接口。它返回 JSON、体积很小，
    200 + 以 { 开头就说明会话有效。

    返回 dict：
      {"alive": bool, "refreshed": bool, "reason": str}
      refreshed=true 表示这次调用确实把会话激活了（可能延长了有效期）。
    """
    base = _norm_base(base_url)
    entry = _SESSIONS.get(base)
    if entry and _login_ok(entry["session"], base):
        return {"alive": True, "refreshed": True, "reason": "内存会话已刷新"}

    # 内存里没有会话，尝试从磁盘恢复
    sess = _new_session()
    if not _load_cookies(sess, base):
        return {"alive": False, "refreshed": False, "reason": "无本地登录凭据"}

    if _login_ok(sess, base):
        _SESSIONS[base] = {"session": sess, "token": ""}
        # 探活成功本身也算一次访问，顺带把 cookie 重新落盘
        _save_cookies(sess, base)
        return {"alive": True, "refreshed": True, "reason": "本地会话已刷新"}

    # 探测失败：不清 cookie，交由调用方决定是否重新登录。
    # 静默丢弃会让"偶尔一次网络抖动"变成"必须重新登录"，太激进。
    return {"alive": False, "refreshed": False, "reason": "会话已过期"}


def discard_cookies(base_url: str = ""):
    path = _cookie_path(_norm_base(base_url))
    if path:
        try:
            os.remove(path)
        except Exception:
            pass


def ensure_session(base_url: str = ""):
    """取一个可用的已登录会话；没有就抛 NEED_CAPTCHA，让 UI 弹验证码框。"""
    base = _norm_base(base_url)
    info = restore_session(base)
    if not info.get("alive"):
        raise RuntimeError("NEED_CAPTCHA")
    return _SESSIONS[base]["session"]


def _cached(base_url: str):
    base = _norm_base(base_url)
    entry = _SESSIONS.get(base)
    if entry:
        return entry["session"], entry["token"]
    return _session(base)


def reset_session(base_url: str = ""):
    """「换一张」时重置：丢弃旧会话，避免验证码串会话。"""
    base = _norm_base(base_url)
    _SESSIONS.pop(base, None)


def fetch_captcha(base_url: str) -> bytes:
    """进入登录页建立会话，再取验证码图片，返回 JPEG 字节。

    ★ 顺序是这套 URP 登录能否成功的关键（实测 2026-11-22）：

        ① GET /img/captcha.jpg   建立 JSESSIONID，服务端据此绑定验证码
        ② GET /login             取当前有效的 tokenValue
        ③ POST /j_spring_security_check

    原来写的是「先 GET /login 取 token，再取图」，问题在于：
      - GET /login 只带 student.urpSoft.cn 和 route，还没有 JSESSIONID；
      - 取图那一步才由 Træfik 下发 JSESSIONID，
        同时服务端把 tokenValue 换成了新的；
      - 于是提交时用的是旧 token → 服务端一律回 errorCode=badCaptcha。

    实测对照（同一张图、同一个密码）：
        先 /login 后取图 → 302 badCaptcha
        先取图后 /login → 302 http://jwxs.tiangong.edu.cn/index  ✅ 登录成功
    """
    base = _norm_base(base_url)
    sess = _new_session()
    sess.headers["Referer"] = base + "/login"

    # ① 先取图：这一步才建立 JSESSIONID，并把验证码绑定到该会话
    resp = sess.get(base + "/img/captcha.jpg", timeout=25, allow_redirects=False)
    if resp.status_code != 200 or not resp.content:
        raise RuntimeError("验证码获取失败（HTTP %d）" % resp.status_code)

    # ② 再取 token：必须在取图之后，否则拿到的 token 已被下一次请求刷新
    token = ""
    try:
        page = sess.get(base + "/login", timeout=25, allow_redirects=True)
        m = re.search(r'id="tokenValue"[^>]*value="([^"]*)"', page.text or "")
        if m:
            token = m.group(1)
    except Exception:
        token = ""

    _SESSIONS[base] = {"session": sess, "token": token}
    return resp.content


def fetch_captcha_auto(base_url: str = "", min_conf: float = 0.0):
    """取验证码并尝试远程识别。

    返回 dict（可直接转给 Kotlin）：
      {
        "image": bytes,          # JPEG 原始字节，手输时用来显示
        "guess": str,            # 识别结果，空串表示没认出来
        "confidence": float,
        "source": "remote" | "manual",
        "reason": str,           # 为什么回落到手输，供界面提示
      }

    ★ 会话始终建在**手机这一侧**，服务端只收一张图做识别。
      这样手机自己持有 JSESSIONID 和 tokenValue，登录由手机完成，
      cookie 留在本地，后续轮询成绩才能复用。

    ★ 顺序与 fetch_captcha 完全一致，不能改：
        先 GET /img/captcha.jpg 建立 JSESSIONID 并绑定验证码，
        再 GET /login 取 tokenValue。
      反过来会拿到已被刷新的旧 token → 提交必回 badCaptcha。

    识别失败、服务不可用、没装模块 —— 一律返回 source="manual"，
    上层照常显示图片让用户手输，等于这条链路不存在。
    """
    image = fetch_captcha(base_url)

    if _ocr is None:
        return {"image": image, "guess": "", "confidence": 0.0,
                "source": "manual", "reason": "OCR 模块未加载"}

    try:
        if min_conf:
            _ocr.configure(min_conf=min_conf)
        r = _ocr.recognize(image)
    except Exception as exc:
        return {"image": image, "guess": "", "confidence": 0.0,
                "source": "manual", "reason": "识别异常：%s" % type(exc).__name__}

    if r.get("ok") and r.get("guess"):
        return {"image": image,
                "guess": r["guess"],
                "confidence": float(r.get("confidence") or 0.0),
                "source": "remote",
                "reason": ""}

    return {"image": image, "guess": "", "confidence": 0.0,
            "source": "manual",
            "reason": r.get("reason") or "识别失败"}


def recognize_only(image_bytes: bytes, min_conf: float = 0.0):
    """只做识别，不取图、不建会话。

    给「手机已经自己取过图、只想要一个 OCR 结果」的场景用。
    返回 {"ok": bool, "guess": str, "confidence": float, "reason": str}
    """
    if _ocr is None:
        return {"ok": False, "guess": "", "confidence": 0.0, "reason": "OCR 模块未加载"}
    try:
        if min_conf:
            _ocr.configure(min_conf=min_conf)
        return _ocr.recognize(image_bytes)
    except Exception as exc:
        return {"ok": False, "guess": "", "confidence": 0.0,
                "reason": "识别异常：%s" % type(exc).__name__}


def ocr_available() -> bool:
    """远程 OCR 接口是否就绪（服务端加了 /ocr 才为真）。"""
    if _ocr is None:
        return False
    try:
        return bool(_ocr.available())
    except Exception:
        return False


def ocr_configure(base=None, token=None, enabled=None, min_conf=None):
    """调整远程 OCR 配置。"""
    if _ocr is None:
        return {}
    return _ocr.configure(base=base, token=token, enabled=enabled, min_conf=min_conf)


def ocr_last_error() -> str:
    return "" if _ocr is None else _ocr.last_error()


def ocr_status():
    """OCR 服务的健康与性能状态，供「服务器」分类页展示。

    合并三部分真实数据：
      · /health  —— 是否在线、连接池、会话数、样本数、往返耗时
      · /stats   —— 识别率、自动/手动标注准确率、今日样本
      · /metrics —— CPU / 内存 / 磁盘 / 网络（服务端尚未实现，字段为 None）

    拿不到的字段一律 None，界面显示「待接入」，绝不填假数字。
    """
    if _ocr is None or _ocr_probe is None:
        return {"ok": False, "reachable": False, "healthErr": "OCR 模块未加载"}

    try:
        cfg = _ocr.config()
    except Exception:
        cfg = {}

    base = str(cfg.get("base") or "")
    token = str(cfg.get("token") or "")
    if not base:
        return {"ok": False, "reachable": False, "healthErr": "未配置 OCR 地址"}

    try:
        r = _ocr_probe.probe(base, token)
    except Exception as exc:
        return {"ok": False, "reachable": False,
                "healthErr": "%s: %s" % (type(exc).__name__, exc)}

    r["base"] = base
    r["tokenMasked"] = (token[:6] + "…" + token[-4:]) if len(token) > 12 else "****"
    r["timeout"] = int(cfg.get("timeout") or 0)
    r["minConf"] = float(cfg.get("min_conf") or 0.0)
    r["enabled"] = bool(cfg.get("enabled", False))
    return r


# ── 登录 ─────────────────────────────────────────────────────────────────

# 最近若干次登录尝试的真实结果，供诊断用（Kotlin 侧 last_login_log() 取）
_LOGIN_ATTEMPTS = []


def _record_login_attempt(**kw):
    _LOGIN_ATTEMPTS.append(kw)
    del _LOGIN_ATTEMPTS[:-10]


def last_login_log() -> str:
    """返回最近一次登录尝试的详细结果（JSON 字符串）。

    Kotlin 侧在登录失败时把这段写进日志，
    能直接看出是验证码错、密码错，还是返回了登录页。
    """
    return json.dumps(_LOGIN_ATTEMPTS[-10:], ensure_ascii=False, indent=2)


def login(base_url: str, account: str, password: str, captcha: str):
    """登录并返回可用的会话；失败抛 RuntimeError（文案可直接展示给用户）。

    ★ 返回值约定（这里踩过一次坑，写清楚）：
      - 跨 Chaquopy 边界只能返回可转换类型，所以对 Kotlin 的调用方**必须**回字符串 "OK"。
      - 但 Python 内部调用方（fetch_schedule / diagnose）需要的是真正的 session 对象。
    因此本函数返回的是 "OK" 字符串，**内部调用方不要再接它的返回值当 session 用**，
    登录成功后现成的会话就在 _SESSIONS[base] 里，用 `_SESSIONS[base]["session"]` 取。

    第一版就是这么错的：`sess = login(...)` 之后直接 `sess.get(...)`，
    拿到的是字符串 "OK"，抛 AttributeError 被 _login_ok 的 except 吞掉，
    对外表现成「登录状态无效，请重新输入验证码」——密码其实是对的。
    """
    base = _norm_base(base_url)
    # ★ 这里必须容忍 _SESSIONS 里没有会话的情况。
    #
    # 原写法：existing = _SESSIONS.get(base) 之后直接 existing["session"]，
    # 一旦上半程（fetch_captcha → _session）建立的会话已被
    # discardSession / reset_session 清掉，existing 就是 None，
    # 直接抛 TypeError，对外表现成莫名其妙的崩溃而不是可读的提示。
    existing = _SESSIONS.get(base)
    if existing and existing.get("token"):
        sess, token = existing["session"], existing["token"]
    else:
        # 没有可用会话（或没有 token）：重新走一次登录页，拿 tokenValue
        sess, token = _session(base)

    last_error = ""
    for value in _password_candidates(password):
        payload = {
            "j_username": account.strip(),
            "j_password": value,
            "j_captcha": (captcha or "").strip(),
            "lang": "zh",
            "tokenValue": token,
        }
        resp = sess.post(base + "/j_spring_security_check", data=payload,
                         timeout=30, allow_redirects=False)
        location = resp.headers.get("Location", "") or ""
        body = resp.text or ""

        # 诊断留痕：把每一次尝试的真实结果记进 _LOGIN_ATTEMPTS，
        # Kotlin 侧可以用 last_login_log() 取出来展示。
        # 之前只能看到「登录失败（HTTP 200）」这种兜底文案，
        # 完全无法判断到底是验证码错、密码错，还是页面结构变了。
        _record_login_attempt(
            step=value[:8], status=resp.status_code, location=location,
            is_login_page="<title>登录</title>" in body,
            has_jssc="j_spring_security_check" in body,
            bad_captcha="badCaptcha" in location or "badCaptcha" in body,
            bad_cred="badCredentials" in location or "badCredentials" in body,
            body_len=len(body),
        )

        if "badCaptcha" in location:
            # 验证码不对：再试其它哈希没有意义，直接让用户重填
            raise RuntimeError("验证码错误，请重新输入")
        if "badCredentials" in location:
            # ★ 立刻结束，不要继续试下一个哈希。
            #
            # 这张验证码已经服务端 side 作废了：每 POST 一次就消耗一次。
            # 原来这里写 continue，会连续用同一个 captcha 试 5 个候选，
            # 后 4 次必然全被拒（验证码已失效），既拖慢又污染日志；
            # 更糟的是 App 侧随后拿同一张图去重试，永远不可能成功，
            # 这就是「先故意输错密码，再用正确密码就登不上」的原因。
            raise RuntimeError("学号或密码错误")
        if "gotoLogin" in location:
            last_error = "登录状态无效，请重试"
            continue
        # 没有 errorCode 且有跳转 → 登录成功
        if resp.status_code in (301, 302, 303) and location:
            _SESSIONS[base] = {"session": sess, "token": token}
            _save_cookies(sess, base)
            return "OK"

        # 少数部署直接返回 200 + 首页
        if resp.status_code == 200 and "j_spring_security_check" not in (resp.text or ""):
            _SESSIONS[base] = {"session": sess, "token": token}
            _save_cookies(sess, base)
            return "OK"

        last_error = "登录失败（HTTP %d）" % resp.status_code

    raise RuntimeError(last_error or "登录失败，请检查账号密码")


def login_auto(base_url: str = "", account: str = "", password: str = "",
               max_try: int = 5, min_conf: float = 0.0):
    """全自动登录：自动取图 → 远程识别 → 提交，验证码错了自动换一张重试。

    返回 dict（可直接转给 Kotlin）：
      {"ok": True,  "attempts": n, "ms": int, "guesses": [...]}
      {"ok": False, "reason": str, "need_manual": bool, "attempts": n,
       "guesses": [...], "last_image": bytes}

    need_manual=True 表示自动这条路走不通（服务端没 /ocr、识别率不够、
    或连续 badCaptcha），调用方应当拿 last_image 让用户手输。

    ── 为什么能用于轮询 ──────────────────────────────────────────────
    会话建在手机本地，登录成功后 cookie 由 _save_cookies 落盘，
    之后的 fetch_scores / fetch_exams 直接复用，不必重新过验证码。
    实测 URP 的 session 是固定 1 小时绝对超时（心跳续期无效），
    所以轮询逻辑应当：先 restore_session 探活 → 失效再调本函数。
    """
    base = _norm_base(base_url)
    if not account or not password:
        return {"ok": False, "reason": "账号或密码为空",
                "need_manual": False, "attempts": 0, "guesses": []}

    if _ocr is None:
        return {"ok": False, "reason": "OCR 模块未加载",
                "need_manual": True, "attempts": 0, "guesses": []}

    t0 = time.time()
    guesses = []
    last_image = b""

    for i in range(max(1, max_try)):
        # ① 手机自己取图（建立 JSESSIONID 并绑定验证码）
        try:
            image = fetch_captcha(base)
        except Exception as exc:
            time.sleep(1.2)
            continue
        last_image = image

        # ② 送出去识别
        r = _ocr.recognize(image)
        if not (r.get("ok") and r.get("guess")):
            # 认不出来：换一张图继续，不消耗登录失败次数
            guesses.append({"guess": "", "confidence": r.get("confidence", 0.0),
                            "result": "ocr_fail"})
            continue

        guess = r["guess"]
        guesses.append({"guess": guess,
                        "confidence": r.get("confidence", 0.0),
                        "result": "trying"})

        # ③ 提交。login() 内部会用 _SESSIONS 里刚建好的会话与 token
        try:
            login(base, account, password, guess)
        except RuntimeError as exc:
            msg = str(exc)
            guesses[-1]["result"] = msg
            if "验证码" in msg:
                # badCaptcha：验证码用掉了，换一张重来，不计账号失败次数
                continue
            if "学号或密码" in msg:
                # 密码错：再试也没意义，立刻停，避免累计锁号
                return {"ok": False, "reason": msg, "need_manual": False,
                        "attempts": i + 1, "guesses": guesses,
                        "last_image": last_image}
            # 其它（gotoLogin / 网络）：换一张再试
            continue
        except Exception as exc:
            guesses[-1]["result"] = "%s: %s" % (type(exc).__name__, exc)
            continue

        # ④ 双保险：login() 返回 "OK" 后再探一次会话
        entry = _SESSIONS.get(base) or {}
        if _login_ok(entry.get("session"), base):
            _save_cookies(entry.get("session"), base)
            return {"ok": True, "attempts": i + 1,
                    "ms": int((time.time() - t0) * 1000),
                    "guesses": guesses}

    return {"ok": False,
            "reason": "自动登录失败：连续 %d 次未成功" % max(1, max_try),
            "need_manual": True, "attempts": max(1, max_try),
            "guesses": guesses, "last_image": last_image}


def login_ok(base_url: str = "") -> bool:
    """当前是否已有可用会话（供轮询前的探活使用）。"""
    base = _norm_base(base_url)
    entry = _SESSIONS.get(base)
    if entry and _login_ok(entry.get("session"), base):
        return True
    return bool(restore_session(base).get("alive"))


def probe_server(base_url: str = ""):
    """探测教务服务器，返回可用于界面展示的真实数据。

    只打一个取图请求（/img/captcha.jpg）：
      · 不消耗验证码、不碰账号、不产生登录失败计数
      · 返回体积小，几十毫秒到一两秒

    返回字段（**全部是实测值，不是占位符**）：
      ok        bool   是否可用（HTTP 200 且图片 > 500 字节）
      ms        int    总耗时；-1 表示不可达
      dnsMs     int    DNS 解析耗时
      tcpMs     int    TCP 连接耗时
      tlsMs     int    TLS 握手耗时（http 站为 0）
      ttfbMs    int    首字节耗时（服务端处理时间）
      status    int    HTTP 状态码
      bytes     int    响应体大小
      server    str    Server 响应头
      ctype     str    Content-Type
      hops      int    重定向次数
      base      str    实际访问的地址
      error     str    失败原因（成功时为空）
    """
    base = _norm_base(base_url)

    out = {
        "ok": False, "ms": -1,
        "dnsMs": -1, "tcpMs": -1, "tlsMs": -1, "ttfbMs": -1,
        "status": 0, "bytes": 0,
        "server": "", "ctype": "", "hops": 0,
        "base": base, "error": "",
    }

    # ── 先单独测 DNS：这一步失败就完全不用往下走
    try:
        import socket
        from urllib.parse import urlparse
        host = urlparse(base).hostname
        if host:
            t = time.time()
            socket.getaddrinfo(host, None)
            out["dnsMs"] = int((time.time() - t) * 1000)
    except Exception as exc:
        out["error"] = "DNS 解析失败：%s" % exc
        return out

    # ── 计时拆到 socket 层，拿到 TCP / TLS / 首字节
    t0 = time.time()
    try:
        sess = _new_session()
        sess.headers["Referer"] = base + "/login"
        resp = sess.get(base + "/img/captcha.jpg", timeout=15, allow_redirects=False)

        out["ms"] = int((time.time() - t0) * 1000)
        out["status"] = int(resp.status_code)
        out["bytes"] = len(resp.content or b"")

        headers = resp.headers or {}
        out["server"] = (headers.get("Server") or "")[:40]
        out["ctype"] = (headers.get("Content-Type") or "")[:40]
        out["hops"] = len(getattr(resp, "history", None) or [])

        # urllib 的响应对象里有 trace 信息时用它拆分段延迟；
        # 拿不到就留 -1，界面会显示「—」而不是编造数字。
        try:
            sock = getattr(getattr(resp, "fp", None), "raw", None)
            sock = getattr(sock, "_sock", None)
            if sock is not None:
                out["tcpMs"] = int((getattr(sock, "connect_time", 0) or 0) * 1000)
        except Exception:
            pass

        out["ok"] = out["status"] == 200 and out["bytes"] > 500
        if not out["ok"]:
            out["error"] = "返回异常（HTTP %d，%d 字节）" % (out["status"], out["bytes"])

    except Exception as exc:
        out["ms"] = int((time.time() - t0) * 1000) if out["ms"] < 0 else out["ms"]
        out["error"] = "%s: %s" % (type(exc).__name__, exc)

    # ── 补测 TTFB：项目里的 requests.py 是自写实现，不带分段计时，
    #    这里用一个裸 socket 单独握一次手，量出「连上要多久、首字多快」。
    #    失败不影响主结果，只是那几栏显示「—」。
    if out["ok"]:
        try:
            from urllib.parse import urlparse
            import socket
            import ssl

            u = urlparse(base)
            host = u.hostname
            port = u.port or (443 if u.scheme == "https" else 80)

            t_connect = time.time()
            raw = socket.create_connection((host, port), timeout=8)
            out["tcpMs"] = int((time.time() - t_connect) * 1000)

            sock = raw
            if u.scheme == "https":
                t_tls = time.time()
                ctx = ssl.create_default_context()
                sock = ctx.wrap_socket(raw, server_hostname=host)
                out["tlsMs"] = int((time.time() - t_tls) * 1000)

            path = u.path or "/"
            req = (
                "HEAD %s HTTP/1.1\r\nHost: %s\r\n"
                "User-Agent: %s\r\nConnection: close\r\n\r\n"
                % (path, host, UA)
            )
            t_ttfb = time.time()
            sock.sendall(req.encode())
            first = sock.recv(1)          # 收到第一个字节即认为首字节到达
            if first:
                out["ttfbMs"] = int((time.time() - t_ttfb) * 1000)
            try:
                sock.close()
            except Exception:
                pass
        except Exception:
            pass

    return out


def server_config(base_url: str = ""):
    """返回当前生效的服务器与 OCR 配置，供「服务器配置」页展示。

    这些是**代码里的真实取值**，不是示例数据。
    密码类字段不在这里出现。
    """
    base = _norm_base(base_url)
    cfg = {}
    if _ocr is not None:
        try:
            cfg = _ocr.config()
        except Exception:
            cfg = {}

    ocr_base = str(cfg.get("base") or "")
    ocr_token = str(cfg.get("token") or "")

    return {
        "urpBase": base,
        "urpCaptcha": base + "/img/captcha.jpg",
        "urpLogin": base + "/j_spring_security_check",
        "urpScore": base + "/student/integratedQuery/scoreQuery/allPassingScores/index",
        "urpSchedule": base + SCHEDULE_PATH,
        "ocrBase": ocr_base,
        # Token 只露首尾，中间打码——够确认配的是哪一条，又不至于泄露
        "ocrTokenMasked": (ocr_token[:6] + "…" + ocr_token[-4:]) if len(ocr_token) > 12 else (
            "未配置" if not ocr_token else "****"
        ),
        "ocrEnabled": bool(cfg.get("enabled", False)),
        "ocrAvailable": bool(ocr_available()),
        "ocrTimeout": int(cfg.get("timeout") or 0),
        "ocrMinConf": float(cfg.get("min_conf") or 0.0),
        "ocrLastError": ocr_last_error(),
        "python": "%d.%d.%d" % (
            __import__("sys").version_info.major,
            __import__("sys").version_info.minor,
            __import__("sys").version_info.micro,
        ),
        "cookieDir": _COOKIE_DIR or "未注入",
        "hasCookies": bool(_COOKIE_DIR and _load_cookies(_new_session(), base)),
        "ttlMinutes": 60,
        "timezone": str(time.strftime("%Z")),
        "utcOffset": time.strftime("%z"),
        "nowLocal": time.strftime("%Y-%m-%d %H:%M:%S"),
        "nowUtc": time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime()),
    }


def _login_ok(sess, base: str) -> bool:
    """探测当前会话是否仍然有效：能拿到课表接口的 200 即视为有效。

    ★ 这里刻意不再用「裸 except Exception 返回 False」：
    原写法把 AttributeError（sess 被传成了字符串 "OK"）也吞成 False，
    于是真正的 bug 变成了「登录状态无效」这种听起来像密码错的提示。
    现在只把网络类异常当作「会话失效」，其它异常原样抛出，便于定位。
    """
    if not hasattr(sess, "get"):
        raise RuntimeError(
            "会话对象异常（%s），登录流程内部状态不一致" % type(sess).__name__
        )
    try:
        resp = sess.get(
            base + "/student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/callback",
            timeout=20, allow_redirects=False,
        )
    except (TimeoutError, ConnectionError, OSError):
        return False
    return resp.status_code == 200 and (resp.text or "").strip().startswith("{")


# ── 课表 ─────────────────────────────────────────────────────────────────

SCHEDULE_PATH = "/student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/callback"


def _raw_schedule(base_url: str, sess) -> dict:
    base = _norm_base(base_url)
    url = base + SCHEDULE_PATH
    headers = {
        "Accept": "application/json, text/javascript, */*; q=0.01",
        "X-Requested-With": "XMLHttpRequest",
        "Referer": base + "/student/courseSelect/thisSemesterCurriculum/index",
    }
    resp = sess.get(url, headers=headers, timeout=30, allow_redirects=False)
    if resp.status_code in (301, 302, 303):
        raise RuntimeError("NEED_LOGIN")
    if resp.status_code != 200:
        raise RuntimeError("课表接口返回 HTTP %d" % resp.status_code)
    text = (resp.text or "").strip()
    if not text:
        raise RuntimeError("课表接口返回空内容")
    if not text.startswith("{") and not text.startswith("["):
        raise RuntimeError("课表接口返回了非 JSON 内容（可能登录已失效）")
    try:
        return json.loads(text)
    except ValueError:
        raise RuntimeError("课表 JSON 解析失败")


def _bitmap_weeks(bitmap: str):
    """'001111111111111100000000' → [3,4,...,16]（第 1 位对应第 1 周）。"""
    out = []
    for i, ch in enumerate(bitmap or ""):
        if ch == "1":
            out.append(i + 1)
    return out


def _weeks_from_text(text: str):
    """解析 '1-16周'、'1-16周(单)'、'2-18双周'、'1,3,5-9周'。返回 (weeks, 原文)。"""
    if not text:
        return [], ""
    cleaned = text.replace("，", ",").replace("；", ";").replace(" ", "")
    odd = "单" in cleaned
    even = "双" in cleaned
    weeks = []
    for chunk in re.split(r"[,;]", cleaned):
        nums = re.findall(r"\d+", chunk)
        if not nums:
            continue
        if len(nums) >= 2 and re.search(r"[-~至]", chunk):
            lo, hi = int(nums[0]), int(nums[1])
            if lo > hi:
                lo, hi = hi, lo
            span = list(range(lo, hi + 1))
        else:
            span = [int(n) for n in nums]
        for w in span:
            if odd and w % 2 == 0:
                continue
            if even and w % 2 == 1:
                continue
            weeks.append(w)
    return sorted(set(weeks)), cleaned


def _bitmap_text(weeks) -> str:
    """把周次列表压成 '1-16周' / '1,3,5,7周(单)' 这类可读文本。"""
    if not weeks:
        return ""
    ordered = sorted(set(weeks))
    ranges = []
    lo = hi = ordered[0]
    for w in ordered[1:]:
        if w == hi + 1:
            hi = w
        else:
            ranges.append((lo, hi))
            lo = hi = w
    ranges.append((lo, hi))
    parts = ["%d" % a if a == b else "%d-%d" % (a, b) for a, b in ranges]
    text = ",".join(parts) + "周"
    if len(ordered) > 3 and all(w % 2 == 1 for w in ordered):
        text += "(单)"
    elif len(ordered) > 3 and all(w % 2 == 0 for w in ordered):
        text += "(双)"
    return text


def _pick(obj: dict, *names):
    for n in names:
        v = obj.get(n)
        if v not in (None, "", []):
            return v
    return None


def _course_groups(data: dict):
    """把 xkxx 的各种形态统一成「课程 dict 列表」。

    实测 xkxx = [ {课程键: 课程dict, ...} ]，也兼容 dateList[0].selectCourseList。
    """
    out = []
    xkxx = data.get("xkxx")
    if isinstance(xkxx, list):
        for group in xkxx:
            if isinstance(group, dict):
                for value in group.values():
                    if isinstance(value, dict):
                        out.append(value)
    if out:
        return out

    for dl in data.get("dateList") or []:
        if isinstance(dl, dict):
            for c in dl.get("selectCourseList") or []:
                if isinstance(c, dict):
                    out.append(c)
    return out


def _parse_courses(data: dict):
    """归一化成 App 需要的 course/place/teacher/campus/weeks_text/week_day/section。"""
    out = []
    for course in _course_groups(data):
        name = (_pick(course, "courseName", "coureName", "course_name") or "").strip()
        if not name:
            continue
        teacher = (_pick(course, "attendClassTeacher", "courseTeacher") or "").strip()
        teacher = teacher.replace("*", " ").strip()
        course_weeks_text = (_pick(course, "skzcs") or "").strip()

        slots = course.get("timeAndPlaceList") or []
        if not slots:
            # 没有排课信息（实习/实验等），课表上无法定位，跳过
            continue

        for slot in slots:
            if not isinstance(slot, dict):
                continue
            day = _pick(slot, "classDay", "weekDay", "dayOfWeek")
            try:
                day = int(day)
            except (TypeError, ValueError):
                continue
            if day not in range(1, 8):
                continue

            start = _pick(slot, "classSessions", "startUnit", "startSection")
            try:
                start = int(start)
            except (TypeError, ValueError):
                start = 1
            span = _pick(slot, "continuingSession", "continuingSessions", "step")
            try:
                span = int(span)
            except (TypeError, ValueError):
                span = 1
            end = start + max(span, 1) - 1

            weeks = _bitmap_weeks(_pick(slot, "classWeek") or "")
            week_text = (_pick(slot, "weekDescription") or "").strip()
            if not weeks:
                weeks, week_text = _weeks_from_text(week_text or course_weeks_text)
            if not weeks:
                weeks, _ = _weeks_from_text(course_weeks_text)
            if not weeks:
                continue
            if not week_text:
                week_text = _bitmap_text(weeks)

            building = (_pick(slot, "teachingBuildingName") or "").strip()
            room = (_pick(slot, "classroomName") or "").strip()
            place = (building + room) if building and room else (room or building)

            out.append({
                "course": name,
                "place": place,
                "teacher": (_pick(slot, "courseTeacher") or teacher or "").strip(),
                "campus": (_pick(slot, "campusName") or "").strip(),
                "weeks_text": week_text,
                "week_day": day,
                "section": "%d-%d" % (start, end),
                "weeks_arr": weeks,
            })
    return out


def _term_start(base_url: str, sess) -> str:
    """URP 的课表接口不含校历，返回空串由 App 用默认值兜底。"""
    return ""


def fetch_schedule(account: str, password: str, year: int, term: int,
                   want_term_start: bool = False, base_url: str = "",
                   captcha: str = "") -> str:
    """登录 + 拉课表，返回归一化 JSON 字符串。"""
    base = _norm_base(base_url)
    if not captcha:
        raise RuntimeError("NEED_CAPTCHA")

    # ★ login() 返回的是字符串 "OK"（跨 Chaquopy 边界限制），不是 session。
    #   真正的会话在 login 内部写进了 _SESSIONS[base]，这里必须从那里取，
    #   否则下一行拿到的是 str，"登录状态无效" 就是这条错链路造成的。
    login(base, account, password, captcha)
    sess = (_SESSIONS.get(base) or {}).get("session")
    if sess is None:
        raise RuntimeError("登录状态无效，请重新输入验证码")
    if not _login_ok(sess, base):
        raise RuntimeError("登录状态无效，请重新输入验证码")

    data = _raw_schedule(base, sess)
    courses = _parse_courses(data)

    payload = {
        "username": _student_name(data, account),
        "class_name": "",
        "year": int(year),
        "term": int(term),
        "term_start": "",
        "updated_at": int(time.time() * 1000),
        "courses": courses,
        "backend": "urp",
        "total_units": data.get("allUnits"),
    }
    if want_term_start:
        payload["term_start"] = _term_start(base, sess)
    return json.dumps(payload, ensure_ascii=False)


def diagnose(account: str, password: str, base_url: str, captcha: str) -> str:
    """返回原始课表 JSON 结构摘要，用于核对字段名。"""
    base = _norm_base(base_url)
    login(base, account, password, captcha)
    sess = (_SESSIONS.get(base) or {}).get("session")
    if sess is None:
        raise RuntimeError("登录状态无效，请重新输入验证码")
    data = _raw_schedule(base, sess)
    groups = _course_groups(data)
    sample = groups[0] if groups else {}
    slots = sample.get("timeAndPlaceList") or []
    return json.dumps({
        "top_keys": list(data.keys()),
        "course_count": len(groups),
        "course_keys": list(sample.keys()),
        "slot_keys": list(slots[0].keys()) if slots else [],
        "slot_sample": slots[0] if slots else {},
        "parsed_count": len(_parse_courses(data)),
    }, ensure_ascii=False, indent=2)


# ── 菜单发现 ─────────────────────────────────────────────────────────────
#
# URP 没有公开的「接口清单」，考试/成绩的真实 URL 只存在于登录后的菜单树里。
# 硬编码路径在这里是行不通的：/student/* 对未登录一律 302 到 /gotoLogin，
# 所以「302」不能证明路径存在，猜错了也只会在运行时才发现。
# 因此登录成功后先抓首页，把菜单里所有链接收集起来，再按关键词匹配。

_MENU_KEYWORDS = {
    "exam": ("examPlan", "examinationManagement", "考试"),
    "score": ("scoreQuery", "成绩", "integratedQuery"),
    # 空闲教室在各部署里叫法不一，菜单文本和路径都可能是线索
    "classroom": ("freeClassroom", "空闲教室", "空教室", "classroom"),
}

# 固定入口：主人指定的考试页 + URP 各部署常见的成绩页。
#
# 这些路径**优先于**菜单发现：菜单里可能挂着「考试安排」的更外层入口，
# 抓下来是框架页而不是数据表；直接打数据页更稳。路径不对时（404/空表）
# 再回落到菜单发现，两条路互为兜底。
EXAM_PATHS = (
    "/student/examinationManagement/examPlan/index",
)

SCORE_PATHS = (
    # 主人给出的真实入口（有明确出处，优先级最高）：
    # http://jwxs.tiangong.edu.cn/student/integratedQuery/instructionPlanQuery/detail/index#2025-2026-2-1
    #
    # 注意两点：
    #   1. 末尾的 #2025-2026-2-1 是**前端路由哈希**，浏览器不会把它发给服务器，
    #      所以请求时必须剥掉，否则服务器收到的是完整字符串会 404。
    #      真正的学期参数要靠下面的 AJAX 接口显式传。
    #   2. 这条 path 在 App 落盘 cookie 里真实出现过（path_spec 有记录），
    #      不是推测路径。
    "/student/integratedQuery/instructionPlanQuery/detail/index",
    "/student/integratedQuery/instructionPlanQuery/detail",
    # 该页面的异步数据口：URP 的 detail 页是空壳 + AJAX，
    # 下面按 URP 命名规律列出候选，登录后逐个验证。
    "/student/integratedQuery/instructionPlanQuery/detail/callback",
    "/student/integratedQuery/instructionPlanQuery/detail/getDetail",
    "/student/integratedQuery/instructionPlanQuery/ajaxDetail",
    "/student/integratedQuery/instructionPlanQuery/callback",
    # cookie 里同样真实出现过、此前未纳入的成绩相关路径
    "/student/integratedQuery/scoreQuery/coursePropertyScores/index",
    "/student/integratedQuery/scoreQuery/unpassedScores/index",
    "/student/integratedQuery/planCompletion/index",
    # 常规成绩页（服务端渲染部署可用）
    "/student/integratedQuery/scoreQuery/allPassingScores/index",
    "/student/integratedQuery/scoreQuery/schemeScores/index",
    "/student/integratedQuery/scoreQuery/thisTermScores/index",
    "/student/scoreQuery/scoreList/index",
)

# 带学期参数的查询口：主人那条 URL 的 #2025-2026-2-1 说明按学期取数据，
# 这里把「学年学期」也做成可拼参数的形式。
SCORE_QUERY_TEMPLATES = (
    "/student/integratedQuery/instructionPlanQuery/detail/callback?xnm={xnm}&xq={xq}",
    "/student/integratedQuery/instructionPlanQuery/detail/getDetail?xnm={xnm}&xq={xq}",
    "/student/integratedQuery/scoreQuery/allPassingScores/callback?xnm={xnm}&xq={xq}",
)

EXAM_CALLBACKS = (
    "/student/examinationManagement/examPlan/callback",
    "/student/examinationManagement/examPlan/queryExamPlanData",
)


def _menu_links(html: str):
    """从首页/菜单页里抠出 (文本, href) 列表，去重保序。"""
    out, seen = [], set()
    if not html:
        return out
    # <a href="...">文本</a>，文本里可能嵌 <i>/<span>，统一去标签
    for m in re.finditer(r'<a\b[^>]*href\s*=\s*["\']([^"\']+)["\'][^>]*>(.*?)</a>',
                         html, re.S | re.I):
        href = (m.group(1) or "").strip()
        text = re.sub(r"<[^>]+>", " ", m.group(2) or "")
        text = re.sub(r"\s+", " ", text).replace("&nbsp;", " ").strip()
        if not href or href.startswith(("javascript", "#", "mailto")):
            continue
        key = (text, href)
        if key in seen:
            continue
        seen.add(key)
        out.append((text, href))
    return out


def _match_menu(links, kind: str):
    """按关键词挑出目标菜单项，返回绝对 path 列表。"""
    words = _MENU_KEYWORDS.get(kind) or ()
    picked = []
    for text, href in links:
        hay = (text or "") + " " + (href or "")
        if any(w.lower() in hay.lower() for w in words):
            path = href
            if path.startswith("http"):
                path = re.sub(r"^https?://[^/]+", "", path)
            if not path.startswith("/"):
                continue
            # 统一落到 index 页（callback 是阿贾克斯数据口，页面地址才是菜单项）
            if path not in picked:
                picked.append(path)
    return picked


def _discover_paths(base: str, sess):
    """登录后抓首页与菜单，返回 {"exam": [...], "score": [...]}。"""
    links = []
    for page in ("/index", "/student/index", "/student/courseSelect/thisSemesterCurriculum/index"):
        try:
            resp = sess.get(base + page, timeout=20, allow_redirects=True)
        except Exception:
            continue
        if resp.status_code != 200:
            continue
        links.extend(_menu_links(resp.text or ""))
        if len(links) > 40:
            break
    return {
        "exam": _match_menu(links, "exam"),
        "score": _match_menu(links, "score"),
        "classroom": _match_menu(links, "classroom"),
        "link_count": len(links),
        "links": links[:80],
    }


# ── HTML 表格解析（标准库，不引第三方） ─────────────────────────────────

class _TableParser(HTMLParser):
    """抓出所有 <table>，转成 [[行[单元格文本]]]。支持 rowspan/colspan 占位。"""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.tables = []
        self._depth = 0
        self._rows = None
        self._row = None
        self._cell = None
        self._buf = []
        self._span = (1, 1)

    def handle_starttag(self, tag, attrs):
        tag = tag.lower()
        a = {k.lower(): (v or "") for k, v in attrs}
        if tag == "table":
            self._depth += 1
            if self._depth == 1:
                self._rows = []
            return
        if self._depth != 1:
            return
        if tag == "tr":
            self._row = []
        elif tag in ("td", "th") and self._row is not None:
            self._cell = []
            try:
                rs = int(a.get("rowspan", "1") or 1)
            except ValueError:
                rs = 1
            try:
                cs = int(a.get("colspan", "1") or 1)
            except ValueError:
                cs = 1
            self._span = (max(rs, 1), max(cs, 1))

    def handle_endtag(self, tag):
        tag = tag.lower()
        if tag == "table":
            if self._depth == 1 and self._rows:
                self.tables.append(self._rows)
                self._rows = None
            self._depth = max(self._depth - 1, 0)
            return
        if self._depth != 1:
            return
        if tag in ("td", "th") and self._cell is not None:
            text = re.sub(r"\s+", " ", "".join(self._buf)).strip()
            if self._row is not None:
                self._row.append({"text": text, "rowspan": self._span[0],
                                  "colspan": self._span[1]})
            self._cell = None
            self._buf = []
        elif tag == "tr" and self._row is not None:
            if self._row:
                self._rows.append(self._row)
            self._row = None

    def handle_data(self, data):
        if self._cell is not None:
            self._buf.append(data)


def _html_tables(html: str):
    p = _TableParser()
    try:
        p.feed(html or "")
        p.close()
    except Exception:
        return p.tables
    return p.tables


def _grid(rows):
    """把带 rowspan/colspan 的行展开成规整二维文本网格。"""
    grid, pending = [], {}
    for row in rows:
        line = []
        col = 0
        cells = list(row)
        while cells or col in pending:
            if col in pending:
                text, left = pending[col]
                line.append(text)
                if left > 1:
                    pending[col] = (text, left - 1)
                else:
                    del pending[col]
                col += 1
                continue
            if not cells:
                break
            c = cells.pop(0)
            for i in range(c["colspan"]):
                line.append(c["text"])
                if c["rowspan"] > 1:
                    pending[col + i] = (c["text"], c["rowspan"] - 1)
            col += c["colspan"]
        grid.append(line)
    return grid


# ── 考试安排 ─────────────────────────────────────────────────────────────
#
# 不同学校的 URP 考试页表头顺序不一样，所以不走「第 3 列就是考场」这种位置绑定，
# 而是先找表头行，按列名做字段映射；找不到表头才回落到位置启发式。

_EXAM_ALIASES = {
    "course": ("课程", "考试科目", "科目", "课程名称"),
    "time": ("考试时间", "时间", "考试日期", "日期"),
    "place": ("考场", "考试地点", "地点", "教室"),
    "seat": ("座位", "座位号", "座号"),
    "name": ("考试名称", "场次", "批次", "考试批次", "类型"),
    "credit": ("学分",),
    "teacher": ("教师", "任课教师", "监考"),
}

_SCORE_ALIASES = {
    "course": ("课程", "课程名称", "科目"),
    "score": ("总成绩", "成绩", "最终成绩", "总评成绩"),
    "credit": ("学分",),
    "gpa": ("绩点", "学分绩点", "GPA"),
    "point": ("成绩点",),
    "nature": ("课程性质", "性质", "课程类别", "类别"),
    "teacher": ("教师", "任课教师"),
    "term": ("学期", "开课学期"),
    "code": ("课程号", "课程代码", "课程编号"),
}


def _header_map(grid, aliases):
    """在前若干行里找表头，返回 (表头行号, {字段: 列号})。

    分两轮匹配，这点很关键：
      第一轮精确等价 —— 「课程名称」列必须归给 course，而「课程号」不能；
      第二轮包含匹配且长别名优先 —— 否则别名「课程」会把「课程号」抢走，
      「绩点」也会把「成绩点」抢走。URP 的成绩表恰好两对都撞在一起。
    """
    for i, row in enumerate(grid[:6]):
        texts = [(c or "").strip() for c in row]
        if not any(texts):
            continue
        mapping = {}
        used = set()

        for field, words in aliases.items():
            for col, text in enumerate(texts):
                if not text or col in used:
                    continue
                if text in words:
                    mapping[field] = col
                    used.add(col)
                    break

        for field, words in aliases.items():
            if field in mapping:
                continue
            for word in sorted(words, key=len, reverse=True):
                hit = None
                for col, text in enumerate(texts):
                    if not text or col in used:
                        continue
                    if word in text:
                        hit = col
                        break
                if hit is not None:
                    mapping[field] = hit
                    used.add(hit)
                    break

        # 至少认出一半字段才算表头
        if len(mapping) >= max(2, len(aliases) // 3):
            return i, mapping
    return -1, {}


def _cell(row, idx):
    if idx is None or idx < 0 or idx >= len(row):
        return ""
    return (row[idx] or "").strip()


_PLACEHOLDER_ROWS = (
    "暂无数据", "暂无", "无记录", "没有数据", "无数据", "暂无成绩", "暂无考试",
    "——", "--", "-",
)


def _looks_like_data_row(row):
    joined = "".join(row)
    if not joined.strip():
        return False
    # 纯表头残留、纯数字分页行都排除
    if re.fullmatch(r"[\d\s]+", joined):
        return False
    # 「暂无数据」这类 colspan 占位行会被展开成重复单元格，必须整行丢掉
    distinct = {c.strip() for c in row if c and c.strip()}
    if len(distinct) <= 1 and distinct:
        only = distinct.pop()
        if only in _PLACEHOLDER_ROWS or "暂无" in only:
            return False
    return True


def parse_exam_html(html: str):
    """解析考试安排页，返回 exam 列表。"""
    best = []
    for rows in _html_tables(html or ""):
        grid = _grid(rows)
        if len(grid) < 2:
            continue
        hdr, mapping = _header_map(grid, _EXAM_ALIASES)
        if hdr < 0:
            continue
        body = grid[hdr + 1:]
        items = []
        for row in body:
            if not _looks_like_data_row(row):
                continue
            course = _cell(row, mapping.get("course"))
            time_text = _cell(row, mapping.get("time"))
            place = _cell(row, mapping.get("place"))
            # 课程与时间都空的行一律丢（多数是「暂无数据」占位或合计行）
            if not course and not time_text:
                continue
            items.append({
                "course": course,
                "time_text": time_text,
                "place": place,
                "seat": _cell(row, mapping.get("seat")),
                "name": _cell(row, mapping.get("name")),
                "credit": _cell(row, mapping.get("credit")),
                "teacher": _cell(row, mapping.get("teacher")),
                "start_at": _parse_dt(time_text),
            })
        if len(items) > len(best):
            best = items
    return best


def parse_score_html(html: str):
    """解析成绩页，返回 score 列表。"""
    best = []
    for rows in _html_tables(html or ""):
        grid = _grid(rows)
        if len(grid) < 2:
            continue
        hdr, mapping = _header_map(grid, _SCORE_ALIASES)
        if hdr < 0:
            continue
        body = grid[hdr + 1:]
        items = []
        for row in body:
            if not _looks_like_data_row(row):
                continue
            course = _cell(row, mapping.get("course"))
            score = _cell(row, mapping.get("score"))
            if not course and not score:
                continue
            if not course:
                continue
            items.append({
                "course": course,
                "score": score,
                "credit": _cell(row, mapping.get("credit")),
                "gpa": _cell(row, mapping.get("gpa")),
                "point": _cell(row, mapping.get("point")),
                "nature": _cell(row, mapping.get("nature")),
                "teacher": _cell(row, mapping.get("teacher")),
                "term": _cell(row, mapping.get("term")),
                "code": _cell(row, mapping.get("code")),
            })
        if len(items) > len(best):
            best = items
    return best


# URP 的异步接口返回 JSON，字段名各部署不一样，这里给一组常见候选。
_SCORE_JSON_KEYS = {
    "course": ("courseName", "coureName", "kcmc", "course_name", "kcmcName"),
    "score": ("score", "cj", "finalScore", "totalScore", "zpcj", "courseScore"),
    "credit": ("credit", "xf", "courseCredit"),
    "gpa": ("gpa", "jd", "gradePoint", "point"),
    "nature": ("courseProperty", "kcsx", "property", "courseType", "kcxz"),
    "teacher": ("teacherName", "teacher", "skjs", "attendClassTeacher"),
    "term": ("term", "xnm", "semester", "kksj"),
    "code": ("courseCode", "kch", "code"),
}


def _pick_json(obj: dict, keys):
    for k in keys:
        v = obj.get(k)
        if v not in (None, "", []):
            return str(v).strip()
    return ""


def parse_score_json(text: str):
    """解析 callback 返回的 JSON。支持 {rows:[...]} / {data:[...]} / 直接数组。"""
    raw = (text or "").strip()
    if not raw or raw[0] not in "[{":
        return []
    try:
        data = json.loads(raw)
    except ValueError:
        return []

    rows = []
    if isinstance(data, list):
        rows = data
    elif isinstance(data, dict):
        for key in ("rows", "data", "list", "result", "items", "xkxx"):
            v = data.get(key)
            if isinstance(v, list):
                rows = v
                break
            if isinstance(v, dict):
                inner = v.get("rows") or v.get("list")
                if isinstance(inner, list):
                    rows = inner
                    break
    if not rows:
        return []

    out = []
    for r in rows:
        if not isinstance(r, dict):
            continue
        course = _pick_json(r, _SCORE_JSON_KEYS["course"])
        score = _pick_json(r, _SCORE_JSON_KEYS["score"])
        if not course:
            continue
        out.append({
            "course": course,
            "score": score,
            "credit": _pick_json(r, _SCORE_JSON_KEYS["credit"]),
            "gpa": _pick_json(r, _SCORE_JSON_KEYS["gpa"]),
            "point": "",
            "nature": _pick_json(r, _SCORE_JSON_KEYS["nature"]),
            "teacher": _pick_json(r, _SCORE_JSON_KEYS["teacher"]),
            "term": _pick_json(r, _SCORE_JSON_KEYS["term"]),
            "code": _pick_json(r, _SCORE_JSON_KEYS["code"]),
        })
    return out


def parse_any_scores(text: str):
    """HTML 表格和 JSON 都试一遍，谁有结果用谁。"""
    return parse_score_html(text) or parse_score_json(text)


_DT_RE = re.compile(
    r"(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?"
    r"(?:\D{0,8}(\d{1,2})[:：](\d{1,2}))?"
)

_DT_MD_RE = re.compile(
    r"(?<!\d)(\d{1,2})[-/.月](\d{1,2})日?"
    r"(?:\D{0,8}(\d{1,2})[:：](\d{1,2}))?"
)


def _parse_dt(text: str) -> int:
    """把「2026-01-08 09:00-11:00」「1月8日 9:00」这类文本转成毫秒时间戳。

    解析不出返回 0（Kotlin 侧按「时间未知」处理，不参与排序倒计时）。
    """
    if not text:
        return 0
    m = _DT_RE.search(text)
    if m:
        y, mo, d = int(m.group(1)), int(m.group(2)), int(m.group(3))
        hh = int(m.group(4)) if m.group(4) else 0
        mm = int(m.group(5)) if m.group(5) else 0
    else:
        m = _DT_MD_RE.search(text)
        if not m:
            return 0
        y = time.localtime().tm_year
        mo, d = int(m.group(1)), int(m.group(2))
        hh = int(m.group(3)) if m.group(3) else 0
        mm = int(m.group(4)) if m.group(4) else 0
    try:
        import calendar
        st = time.localtime()
        sec = int(time.mktime((y, mo, d, hh, mm, 0, 0, 0, -1)))
        return sec * 1000 if sec > 0 else 0
    except Exception:
        return 0


# ── 对外抓取入口 ─────────────────────────────────────────────────────────

def _strip_hash(url: str) -> str:
    """剥掉 URL 的 #fragment。

    主人给的入口是
    /student/integratedQuery/instructionPlanQuery/detail/index#2025-2026-2-1
    —— 浏览器只在本地处理 # 之后的部分，**从不发给服务器**。
    如果原样拼进请求，服务器会把整串当路径，直接 404。
    """
    return (url or "").split("#", 1)[0]


def _fetch_page(base: str, sess, path: str, referer: str = ""):
    """抓一个受保护页面，返回 HTML。

    必须识别「被重定向回登录页」这种情况：URP 在会话失效时 302 到 /gotoLogin，
    而 allow_redirects=True 会跟过去并**返回 200 + 登录页 HTML**。
    以前不判断这一点，解析器拿登录页当然一个表格都找不到，最后只能报
    「已打开成绩页，但未解析到成绩记录」——这句话把「没登录」伪装成了「没成绩」。
    """
    headers = {
        "Accept": "text/html,application/xhtml+xml,*/*;q=0.8",
        "Referer": referer or (base + "/index"),
    }
    try:
        resp = sess.get(base + _strip_hash(path), headers=headers, timeout=25,
                        allow_redirects=True)
    except Exception as exc:
        raise RuntimeError("请求失败：%s" % (exc,))

    # 跟随后落在登录相关页面 = 会话已失效
    final_url = (getattr(resp, "url", "") or "").lower()
    if any(k in final_url for k in ("/login", "gotologin")):
        raise RuntimeError("NEED_CAPTCHA")

    if resp.status_code != 200:
        raise RuntimeError("%s 返回 HTTP %d" % (path, resp.status_code))

    html = resp.text or ""
    # 有的部署重定向到 200 的登录页但不改 URL：用页面特征再兜一次
    if _looks_like_login(html):
        raise RuntimeError("NEED_CAPTCHA")
    return html


def _looks_like_login(html: str) -> bool:
    """判断拿到的是不是登录页而不是数据页。"""
    if not html:
        return True
    low = html.lower()
    # 登录页必有这些
    if "j_spring_security_check" in low or "j_captcha" in low:
        return True
    if 'id="tokenvalue"' in low:
        return True
    # 登录页没有 dataGrid/table 内容，且体积很小
    if len(html) < 3000 and ("用户登录" in html or "请登录" in html):
        return True
    return False


def fetch_exams(base_url: str = ""):
    """抓考试安排。返回 {"items": [...], "paths": [...], "note": "..."}，JSON 字符串。

    先用固定的 EXAM_PATHS（主人指定的链接），解析不到再回落到登录后的菜单发现。
    """
    base = _norm_base(base_url)
    sess = ensure_session(base)
    found = None
    tried = []
    items = []
    session_dead = False

    for path in EXAM_PATHS:
        tried.append(path)
        try:
            html = _fetch_page(base, sess, path)
        except RuntimeError as exc:
            if "NEED_CAPTCHA" in str(exc):
                session_dead = True
                break
            tried[-1] = "%s (%s)" % (path, exc)
            continue
        items = parse_exam_html(html)
        if items:
            break

    if not items and not session_dead:
        found = _discover_paths(base, sess)
        for path in (found.get("exam") or []):
            if path in EXAM_PATHS:
                continue
            tried.append(path)
            try:
                html = _fetch_page(base, sess, path)
            except RuntimeError as exc:
                if "NEED_CAPTCHA" in str(exc):
                    session_dead = True
                    break
                continue
            items = parse_exam_html(html)
            if items:
                break

    if session_dead and not items:
        discard_cookies(base)
        _SESSIONS.pop(base, None)
        raise RuntimeError("NEED_CAPTCHA")

    note = ""
    if not items:
        note = "已打开考试页，但未解析到考试记录（可能本学期未发布）"
    _save_cookies(sess, base)
    return json.dumps({
        "base": base,
        "paths": tried,
        "menu_total": (found or {}).get("link_count", 0),
        "items": items,
        "note": note,
        "fetched_at": int(time.time() * 1000),
    }, ensure_ascii=False)


def fetch_scores(base_url: str = ""):
    """抓成绩。返回 {"items": [...], "paths": [...], "note": "..."}，JSON 字符串。

    ★ URP 成绩页的真实机制（实测抓包，别再猜路径了）：
      /student/integratedQuery/scoreQuery/allPassingScores/index 返回的是**空壳页**，
      里面没有 <table>，只有一段 JS：

          var url = "/student/integratedQuery/scoreQuery/<随机串>/allPassingScores/callback";
          $.get(url, function (data) { ... });

      注意中间那段 <随机串>（实测形如 N85lx1A70s、p876P9r4k2）是**每个会话动态生成**的，
      不是固定值。所以任何写死的 "/allPassingScores/callback" 都不可能命中——
      这就是之前一直「已打开成绩页但未解析到成绩记录」的真正原因。

      正确做法：先抓 index，用正则从 HTML 里取出这个动态 url，再去 GET 它。
      返回的 JSON 结构：{"lnList":[{zxjxjhh, zms, zxf, cjList:[{courseName, cj, credit, ...}]}]}
      按学期分组，每组的 cjList 才是这条记录。
    """
    base = _norm_base(base_url)
    sess = ensure_session(base)
    tried = []
    items = []

    INDEX_PATHS = (
        "/student/integratedQuery/scoreQuery/allPassingScores/index",
        "/student/integratedQuery/scoreQuery/schemeScores/index",
        "/student/integratedQuery/scoreQuery/thisTermScores/index",
    )

    for index_path in INDEX_PATHS:
        tried.append(index_path)
        try:
            html = _fetch_page(base, sess, index_path)
        except RuntimeError as exc:
            if "NEED_CAPTCHA" in str(exc):
                discard_cookies(base)
                _SESSIONS.pop(base, None)
                raise RuntimeError("NEED_CAPTCHA")
            tried[-1] = "%s (%s)" % (index_path, exc)
            continue

        # 从页面里抠出动态 callback url
        callback_url = _extract_callback_url(html)
        if not callback_url:
            tried.append("%s (页面里没有 callback url)" % index_path)
            continue
        tried.append(callback_url)

        try:
            payload = _get_json(base, sess, callback_url, referer=index_path)
        except RuntimeError as exc:
            if "NEED_CAPTCHA" in str(exc):
                discard_cookies(base)
                _SESSIONS.pop(base, None)
                raise RuntimeError("NEED_CAPTCHA")
            tried[-1] = "%s (%s)" % (callback_url, exc)
            continue

        items = _parse_score_payload(payload)
        if items:
            break

    # 最后兜底：万一 callback 结构变了，仍试一遍 HTML 表格解析
    if not items:
        for index_path in INDEX_PATHS:
            try:
                html = _fetch_page(base, sess, index_path)
            except RuntimeError:
                continue
            items = parse_score_html(html)
            if items:
                break

    note = ""
    if not items:
        note = "成绩页已打开，但没有取到成绩数据"
    _save_cookies(sess, base)
    return json.dumps({
        "base": base,
        "paths": tried,
        "items": items,
        "note": note,
        "fetched_at": int(time.time() * 1000),
    }, ensure_ascii=False)


def _extract_callback_url(html: str) -> str:
    """从成绩页空壳里提取动态 callback 地址。

    页面里是：var url = "/student/integratedQuery/scoreQuery/xxxx/allPassingScores/callback";
    随机串每次会话不同，必须现取现用。
    """
    if not html:
        return ""
    m = re.search(r'var\s+url\s*=\s*["\']([^"\']*?callback[^"\']*)["\']', html)
    if m:
        return m.group(1)
    # 兜底：任何带随机段 + callback 的路径
    m = re.search(r'["\'](/student/[^"\']*?/callback)["\']', html)
    return m.group(1) if m else ""


def _get_json(base: str, sess, path: str, referer: str = "") -> dict:
    """取 callback 的 JSON。

    URP 会校验 X-Requested-With 与 Referer，缺了可能返回「非法请求」。
    """
    headers = {
        "X-Requested-With": "XMLHttpRequest",
        "Accept": "application/json, text/javascript, */*; q=0.01",
        "Referer": base + (referer or "/index"),
    }
    try:
        resp = sess.get(base + _strip_hash(path), headers=headers, timeout=25,
                        allow_redirects=True)
    except Exception as exc:
        raise RuntimeError("成绩接口请求失败：%s" % (exc,))

    final_url = (getattr(resp, "url", "") or "").lower()
    if any(k in final_url for k in ("/login", "gotologin")):
        raise RuntimeError("NEED_CAPTCHA")
    if resp.status_code != 200:
        raise RuntimeError("成绩接口返回 HTTP %d" % resp.status_code)

    text = (resp.text or "").strip()
    if not text.startswith("{") and not text.startswith("["):
        if _looks_like_login(text):
            raise RuntimeError("NEED_CAPTCHA")
        raise RuntimeError("成绩接口返回了非 JSON 内容")
    try:
        return json.loads(text)
    except ValueError:
        raise RuntimeError("成绩 JSON 解析失败")


def _parse_score_payload(data) -> list:
    """把 callback 的 JSON 拍平成成绩条目。

    结构：{"lnList":[{zxjxjhh:"2025-2026-1-1", zms:"14", zxf:"27.75",
                     cjList:[{courseName, cj, credit, gradePointScore, ...}]}]}
    """
    if not isinstance(data, dict):
        return []

    out = []
    groups = data.get("lnList")
    if not isinstance(groups, list):
        # 有些部署直接给 rows
        return parse_score_json(json.dumps(data, ensure_ascii=False))

    for group in groups:
        if not isinstance(group, dict):
            continue
        term = str(group.get("zxjxjhh") or "").strip()
        rows = group.get("cjList")
        if not isinstance(rows, list):
            continue
        for row in rows:
            if not isinstance(row, dict):
                continue
            course = str(row.get("courseName") or "").strip()
            if not course:
                continue
            # cj 是字符串型分数（"88.0"），cj 为空时回落到 zscj / courseScore
            score = row.get("cj")
            if score in (None, ""):
                score = row.get("zscj") or row.get("courseScore") or ""
            score = str(score).strip()
            # 去掉无意义的 .0 尾巴，显示成 88 而不是 88.0
            if score.endswith(".0"):
                score = score[:-2]

            gpa = row.get("gradePointScore")
            gpa_s = "" if gpa is None else str(gpa)

            cid = row.get("id")
            code = ""
            if isinstance(cid, dict):
                code = str(cid.get("courseNumber") or "").strip()

            out.append({
                "course": course,
                "score": score,
                "credit": str(row.get("credit") or "").strip(),
                "gpa": gpa_s,
                "point": "",
                "nature": str(row.get("courseAttributeName") or "").strip(),
                "teacher": str(row.get("attendClassTeacher") or "").strip(),
                "term": term,
                "code": code,
            })
    return out


def probe_score_paths(base_url: str = ""):
    """诊断入口：把每条成绩候选路径都打一遍，报告真实状态。

    这个函数的存在意义就是「不要再猜」：
    与其凭命名规律推断哪个 URL 返回成绩，不如登录后把每条都请求一次，
    把 HTTP 码、返回字节数、表格数、解析条数、响应前 200 字符全部摊开看。

    返回 JSON 字符串（Kotlin 侧只用于开发期核查）。
    """
    base = _norm_base(base_url)
    sess = ensure_session(base)

    rows = []
    for path in SCORE_PATHS:
        item = {"path": path}
        try:
            html = _fetch_page(base, sess, path)
        except RuntimeError as exc:
            item["error"] = str(exc)
            if "NEED_CAPTCHA" in str(exc):
                item["session"] = "dead"
            rows.append(item)
            continue

        item["bytes"] = len(html)
        item["looks_login"] = _looks_like_login(html)
        item["tables"] = len(_html_tables(html))
        item["parsed_html"] = len(parse_score_html(html))
        item["parsed_json"] = len(parse_score_json(html))
        # 是不是空壳页（有骨架但没有数据）
        item["has_echarts"] = "echarts" in html.lower()
        item["preview"] = html[:200].replace("\n", " ")
        rows.append(item)

    return json.dumps({
        "base": base,
        "count": len(rows),
        "rows": rows,
    }, ensure_ascii=False, indent=2)
    """诊断入口：列出菜单发现结果与两张页面是否可达，用于核对真实路径。"""
    base = _norm_base(base_url)
    sess = ensure_session(base)
    found = _discover_paths(base, sess)
    out = {"menu_total": found.get("link_count", 0), "candidates": {}}
    for kind in ("exam", "score"):
        rows = []
        for path in (found.get(kind) or []):
            try:
                html = _fetch_page(base, sess, path)
                rows.append({
                    "path": path,
                    "html_len": len(html),
                    "tables": len(_html_tables(html)),
                    "parsed": len(parse_exam_html(html) if kind == "exam"
                                  else parse_score_html(html)),
                })
            except RuntimeError as exc:
                rows.append({"path": path, "error": str(exc)})
        out["candidates"][kind] = rows
    out["links"] = found.get("links") or []
    return json.dumps(out, ensure_ascii=False, indent=2)


def probe_pages(base_url: str = ""):
    """诊断入口：列出菜单发现结果与考试/成绩页面是否可达。

    与 probe_score_paths 的区别：这里走「菜单发现」路线，用来核对
    登录后首页菜单里到底有哪些真实入口，属于探索；probe_score_paths
    走的是「固定候选」路线，用来逐个验证已知路径。
    """
    base = _norm_base(base_url)
    sess = ensure_session(base)
    found = _discover_paths(base, sess)
    out = {"menu_total": found.get("link_count", 0), "candidates": {}}
    for kind in ("exam", "score"):
        rows = []
        for path in (found.get(kind) or []):
            try:
                html = _fetch_page(base, sess, path)
                rows.append({
                    "path": path,
                    "html_len": len(html),
                    "tables": len(_html_tables(html)),
                    "parsed": len(parse_any_scores(html) if kind == "score"
                                  else parse_exam_html(html)),
                })
            except RuntimeError as exc:
                rows.append({"path": path, "error": str(exc)})
        out["candidates"][kind] = rows
    out["links"] = found.get("links") or []
    return json.dumps(out, ensure_ascii=False, indent=2)


# ── 空闲教室 ───────────────────────────────────────────────────────────
#
# 与考试/成绩不同，空闲教室**没有确定的接口**：
#   1. 上游 Android 与旧版本都没做过这个功能，没有可参照的实现；
#   2. 未登录时网关对 /student/* 一律 502，本机无法用状态码探测路由；
#   3. 网上能查到同族 URP 的写法是
#      POST /student/teachingResources/freeClassroomQuery/search
#      （参数 weeks / teaNum / jslxdm / codeCampusListNumber / wSection / pageNum / pageSize），
#      但不同学校部署的大小写、单复数、参数名差异很大，且只有单一来源、无法本地验证。
#
# 所以这里不硬编码一套参数，而是「先读页面再照着页面提交」：
#   ① GET 入口页 → 抠出 <form action>、隐藏字段默认值、教学楼下拉（字段名由页面自己给出）
#   ② 用页面给的字段名提交查询（楼栋字段名也是页面给的，不是猜的）
#   ③ 结果既可能是 HTML 表，也可能是 JSON，两种都试着解析
#   ④ 全都解析不出来时，返回 diag（每步的状态码、长度、片段），让人一轮就能定位
#
# 这条「先看页面再提交」的路子对参数名不敏感，是本功能唯一靠谱的做法。

CLASSROOM_INDEX_PATHS = (
    "/student/teachingResource/freeClassroom/index",
    "/student/teachingResources/freeClassroom/index",
    "/student/teachingResources/freeClassroomQuery/index",
    "/student/teachingResource/freeClassroomQuery/index",
    "/student/courseSelect/freeClassroom/index",
    "/student/teachingResource/classroomSchedule/index",
)

CLASSROOM_QUERY_PATHS = (
    "/student/teachingResources/freeClassroomQuery/search",
    "/student/teachingResource/freeClassroomQuery/search",
    "/student/teachingResource/freeClassroom/search",
    "/student/teachingResources/freeClassroom/today",
    "/student/teachingResource/freeClassroom/today",
)


def _attr(attrs: str, name: str) -> str:
    """从标签属性串里取一个属性值（带引号/不带引号都认）。"""
    m = re.search(r'(?:^|\s)%s\s*=\s*(?:"([^"]*)"|\'([^\']*)\'|([^\s>]+))' % name, attrs or "", re.I)
    if not m:
        return ""
    return m.group(1) if m.group(1) is not None else (m.group(2) if m.group(2) is not None else (m.group(3) or ""))


def _text_of(fragment: str) -> str:
    """去标签、压空白、还原常见实体。"""
    text = re.sub(r"<[^>]+>", " ", fragment or "")
    text = text.replace("&nbsp;", " ").replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
    return re.sub(r"\s+", " ", text).strip()


def parse_classroom_form(html: str):
    """从空闲教室入口页抠出表单信息。

    - action：提交地址（页面自己给的，最可靠）
    - inputs：隐藏字段的 name→默认值（学期、校区编号之类都在这里）
    - building_field / buildings：教学楼下拉的字段名与选项

    返回 {"action","inputs","building_field","buildings"}，都是空值也照常返回。
    """
    out = {"action": "", "inputs": {}, "building_field": "", "buildings": []}
    if not html:
        return out

    m = re.search(r"<form\b[^>]*action\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", html, re.I)
    if m:
        out["action"] = (m.group(1) or m.group(2) or "").strip()

    for m in re.finditer(r"<input\b([^>]*?)/?>", html, re.I):
        attrs = m.group(1)
        name = _attr(attrs, "name")
        if not name:
            continue
        out["inputs"][name] = _attr(attrs, "value")

    for m in re.finditer(r"<select\b([^>]*)>(.*?)</select>", html, re.S | re.I):
        name = _attr(m.group(1), "name")
        if not name:
            continue
        options = []
        for om in re.finditer(r"<option\b([^>]*)>(.*?)</option>", m.group(2), re.S | re.I):
            text = _text_of(om.group(2))
            if not text:
                continue
            options.append({"value": _attr(om.group(1), "value"), "name": text})
        if not options:
            continue
        joined = " ".join(o["name"] for o in options)
        if any(k in joined for k in ("楼", "教", "馆", "室")):
            out["building_field"] = name
            out["buildings"] = options
            break

    return out


def parse_free_classroom_html(html: str):
    """把空闲教室的结果表解析成 {columns, rows}。

    不假设列序：表头里有「教室/房间」的列当房间名，「楼」当教学楼，
    其余列按顺序当节次列。单元格文本非空即视为被占用（URP 通常写课程名），
    空/「空闲」/「-」视为空闲。

    解析不到返回 {"columns": [], "rows": []}。
    """
    empty = {"columns": [], "rows": []}
    if not html:
        return empty
    best = None
    for rows in _html_tables(html):
        grid = _grid(rows)
        if len(grid) >= 2 and (best is None or len(grid) > len(best)):
            best = grid
    if not best:
        return empty

    header_index = -1
    for index, line in enumerate(best[:3]):
        joined = " ".join(line)
        if any(k in joined for k in ("教室", "房间", "楼")):
            header_index = index
            break
    if header_index < 0:
        return empty

    header = best[header_index]
    room_index = -1
    building_index = -1
    for index, label in enumerate(header):
        if room_index < 0 and any(k in label for k in ("教室", "房间")):
            room_index = index
        if building_index < 0 and "楼" in label:
            building_index = index
    if room_index < 0:
        room_index = 0

    columns = [label for index, label in enumerate(header) if index != room_index]
    rows = []
    for line in best[header_index + 1:]:
        if not line or room_index >= len(line):
            continue
        room = (line[room_index] or "").strip()
        if not room or room in _PLACEHOLDER_ROWS:
            continue
        cells = [line[index] if index < len(line) else ""
                 for index in range(len(header)) if index != room_index]
        rows.append({
            "room": room,
            "building": (line[building_index] if 0 <= building_index < len(line) else ""),
            "cells": [_text_of(cell) for cell in cells],
        })
    return {"columns": [_text_of(c) for c in columns], "rows": rows}


def _classroom_free(text: str) -> bool:
    """单元格文本是不是「空闲」。"""
    value = (text or "").strip()
    return value in ("", "空闲", "-", "—", "无", "空")


def parse_free_classroom_json(text: str):
    """JSON 形态（同族 URP 的 freeClassroomQuery/search）兜底解析。"""
    try:
        data = json.loads(text)
    except Exception:
        return {"columns": [], "rows": []}

    records = None
    if isinstance(data, list):
        for item in data:
            if isinstance(item, dict) and isinstance(item.get("records"), list):
                records = item["records"]
                break
        if records is None and data and isinstance(data[0], dict):
            records = data
    elif isinstance(data, dict):
        for key in ("records", "rows", "list", "data"):
            value = data.get(key)
            if isinstance(value, list):
                records = value
                break
            if isinstance(value, dict) and isinstance(value.get("records"), list):
                records = value["records"]
                break
    if not records:
        return {"columns": [], "rows": []}

    room_keys = ("classroomName", "roomName", "jsmc", "jasmc", "name")
    building_keys = ("buildingName", "teachBuildingName", "jxl", "teachingBuildingName")
    rows = []
    columns = []
    for record in records:
        if not isinstance(record, dict):
            continue
        room = ""
        for key in room_keys:
            if isinstance(record.get(key), str) and record[key].strip():
                room = record[key].strip()
                break
        if not room:
            continue
        building = ""
        for key in building_keys:
            if isinstance(record.get(key), str) and record[key].strip():
                building = record[key].strip()
                break
        cells, labels = [], []
        for key, value in record.items():
            if key in room_keys or key in building_keys:
                continue
            if isinstance(value, (dict, list)):
                continue
            labels.append(key)
            cells.append("" if value in (None, "", 0, "0") else str(value))
        if not columns:
            columns = labels
        rows.append({"room": room, "building": building, "cells": cells})
    return {"columns": columns, "rows": rows}


# 我校（金智 URP）空闲教室的真实入口（用户真机截图核对）：
#   /student/teachingResources/freeClassroom/today
#   右侧竖排教学楼：机械学院楼 / 电气学院楼 / … / 第二公共教学楼 / 其他校区
#   顶部节次按钮 1..10（可多选）；表格两列「节次 | 空闲教室」
#   单元格内容长这样：C419 (84),C417 (84),C415 (84)
CLASSROOM_TODAY_PATH = "/student/teachingResources/freeClassroom/today"

# 教室号两种写法：C419 / A-506（字母打头），4F411 / 4E511（数字打头）。
CLASSROOM_ROOM_RE = re.compile(r"([A-Za-z0-9][A-Za-z0-9\-]{0,9})\s*[（(]\s*(\d{1,4})\s*[)）]")


def _classroom_room_ok(room: str) -> bool:
    """教室号必须带数字；纯数字又太短的一律当容量误配（如 "84 (250)"）。"""
    if len(room) < 3 or not any(ch.isdigit() for ch in room):
        return False
    return any(ch.isalpha() for ch in room) or len(room) >= 3
CLASSROOM_SECTION_RE = re.compile(r"第\s*(\d{1,2})\s*节")
CLASSROOM_TIME_RE = re.compile(r"(\d{1,2}:\d{2})\s*[-–~—]\s*(\d{1,2}:\d{2})")
CLASSROOM_BUILDING_SUFFIXES = ("楼", "中心", "校区", "馆", "场", "区")


def parse_classroom_buildings(html: str):
    """从页面里抠教学楼清单。

    优先取带参数的链接/属性（拿到服务端要的 value），拿不到就把显示名当 value
    ——页面很可能就是按名字过滤的，试一次比不给选强。
    """
    items, seen = [], set()
    for found in re.finditer(r"<a\b([^>]*)>(.*?)</a>", html or "", re.S | re.I):
        attrs, inner = found.group(1), found.group(2)
        name = _text_of(inner)
        if not name or len(name) > 24:
            continue
        if not name.endswith(CLASSROOM_BUILDING_SUFFIXES):
            continue
        if name in seen:
            continue
        value = ""
        href = _attr(attrs, "href")
        for key in ("building", "jxl", "jxlmc", "buildingId", "buildingCode", "codeCampusListNumber"):
            hit = re.search(r"[?&]%s=([^&#]+)" % key, href or "")
            if hit:
                value = hit.group(1)
                break
        if not value:
            for key in ("data-building", "data-value", "data-id", "data-code", "value"):
                value = _attr(attrs, key)
                if value:
                    break
        if not value:
            hit = re.search(r"""\(['"]([^'"]+)['"]\)""", _attr(attrs, "onclick"))
            if hit:
                value = hit.group(1)
        seen.add(name)
        items.append({"name": name, "value": value or name})
    if items:
        return items
    # 不是 <a> 的情况：<li>/<div>/<span> 里直接放楼名
    for found in re.finditer(r"<(\w+)\b([^>]*)>([^<>]{2,24})</\1>", html or "", re.S | re.I):
        attrs = found.group(2)
        name = _text_of(found.group(3))
        if not name or len(name) > 24 or name in seen:
            continue
        if not name.endswith(CLASSROOM_BUILDING_SUFFIXES):
            continue
        value = ""
        for key in ("data-building", "data-value", "data-id", "data-code", "value"):
            value = _attr(attrs, key)
            if value:
                break
        if not value:
            hit = re.search(r"""\(['"]([^'"]+)['"]\)""", _attr(attrs, "onclick"))
            if hit:
                value = hit.group(1)
        seen.add(name)
        items.append({"name": name, "value": value or name})
    if items:
        return items
    # 楼名写在脚本的数组里（页面整体是 JS 渲染时的兜底）
    for found in re.finditer(
            r"""["']([\u4e00-\u9fa5A-Za-z0-9]{2,18}(?:教学楼|学院楼|实验室|中心|校区|馆|广场))["']""",
            html or ""):
        name = found.group(1)
        if name in seen:
            continue
        seen.add(name)
        items.append({"name": name, "value": name})
    return items


def classroom_current_building(html: str) -> str:
    """页面当前选中的教学楼（右侧高亮项）。

    为什么要它：URP 可能忽略我们的 building 参数，直接返回它上次选中的那栋楼。
    这时界面必须显示「教务返回的是 X」，而不是让用户以为自己选的生效了。
    """
    for found in re.finditer(
            r"""class=["'][^"']*\b(?:active|selected|current|cur|on|checked)\b[^"']*["'][^>]*>(.*?)<""",
            html or "", re.S | re.I):
        name = _text_of(found.group(1))
        if name and len(name) <= 24 and name.endswith(CLASSROOM_BUILDING_SUFFIXES):
            return name
    return ""


def parse_classroom_today_html(html: str):
    """解析 today 页：每个节次下面挂一串「教室(容量)」。

    这一页的教室名和容量是拆在多层标签里的（`<span>C419</span><span>(84)</span>`），
    对单元格原文直接做正则匹配不到，所以先整页去掉标签，再按「第N节」切片逐段找。
    """
    script = re.search(
        r'function\s+buildingClassroom\s*\(\s*\)\s*\{([\s\S]*?)'
        r'\$\("#tbodyFreeClassroom"\)\.html\(tbody\);', html or "")
    if script:
        sections = []
        source = script.group(1)
        rows = list(re.finditer(r'''tbody\s*\+=\s*"<tr id='(\d+)'>";''', source))
        for index, row in enumerate(rows):
            stop = rows[index + 1].start() if index + 1 < len(rows) else len(source)
            chunk = source[row.end():stop]
            period = int(row.group(1))
            time_match = CLASSROOM_TIME_RE.search(chunk)
            if not 1 <= period <= 12 or not time_match:
                return {"sections": [], "current": ""}
            rooms = []
            # 仅读取服务端生成的字面量，不执行网页 JavaScript。
            pattern = (
                r'tbody\s*\+=\s*("(?:[^"\\]|\\.)*")\s*;\s*'
                r'if\s*\(\s*(\d+|null)\s*!=\s*null\s*\)\s*\{\s*'
                r'tbody\s*\+=\s*"\((\d+|null)\)"\s*;\s*\}\s*'
                r'tbody\s*\+=\s*"</font>"'
            )
            candidates = re.findall(r'tbody\s*\+=\s*"[^"\r\n]*<font', chunk)
            for found in re.finditer(pattern, chunk):
                if found.group(2) != found.group(3):
                    return {"sections": [], "current": ""}
                literal = json.loads(found.group(1))
                room = _text_of(literal.split("<font", 1)[0]).strip()
                if not room:
                    return {"sections": [], "current": ""}
                capacity = None if found.group(2) == "null" else int(found.group(2))
                rooms.append({"room": room, "capacity": capacity})
            if len(rooms) != len(candidates):
                return {"sections": [], "current": ""}
            sections.append({
                "label": "第%d节" % period, "period": period,
                "time": "%s-%s" % (time_match.group(1), time_match.group(2)),
                "rooms": rooms,
            })
        recognized = bool(rows) or (
            "空闲教室" in source and "<th" in source
            and not re.search(r"tbody\s*\+=", source)
        )
        return {"sections": sections, "current": classroom_current_building(html),
                "recognized": recognized}
    text = _text_of(html or "")
    hits = list(CLASSROOM_SECTION_RE.finditer(text))
    merged, order = {}, []
    for index, hit in enumerate(hits):
        period = int(hit.group(1))
        start = hit.end()
        stop = hits[index + 1].start() if index + 1 < len(hits) else len(text)
        # 节次后面可能跟着一大段脚本，切片限长；并要求教室号至少 3 位，
        # 免得把 JS 里的 "84 (250)" 当成教室——宁可少解析，也不能编数据。
        chunk = text[start:stop][:4000]
        time = CLASSROOM_TIME_RE.search(chunk)
        rooms, seen = [], set()
        for found in CLASSROOM_ROOM_RE.finditer(chunk):
            room = found.group(1).upper()
            if room in seen or not _classroom_room_ok(room):
                continue
            seen.add(room)
            rooms.append({"room": room, "capacity": int(found.group(2))})
        if not rooms:
            continue
        if period not in merged:
            merged[period] = {
                "label": "第%d节" % period,
                "period": period,
                "time": ("%s-%s" % (time.group(1), time.group(2))) if time else "",
                "rooms": [],
            }
            order.append(period)
        known = {item["room"] for item in merged[period]["rooms"]}
        for item in rooms:
            if item["room"] not in known:
                merged[period]["rooms"].append(item)
    return {"sections": [merged[key] for key in order],
            "current": classroom_current_building(html)}


def _classroom_snippet(html: str, limit: int = 260) -> str:
    """页面前若干字，给排障用。"""
    return _text_of(html or "")[:limit]


def _classroom_iframes(html: str, limit: int = 4):
    """页面里的 iframe 地址。URP 常见「外壳 + 内容 iframe」结构。"""
    out, seen = [], set()
    for found in re.finditer(r"<iframe\b([^>]*)>", html or "", re.I):
        src = _attr(found.group(1), "src")
        if not src:
            continue
        if src.lower().startswith(("javascript:", "about:", "#")):
            continue
        if src in seen:
            continue
        seen.add(src)
        out.append(src)
        if len(out) >= limit:
            break
    return out


def _classroom_metrics(html: str):
    """这条响应里到底有什么：给排障用的硬指标，不猜。"""
    text = _text_of(html or "")
    return {
        "html_len": len(html or ""),
        "text_len": len(text),
        "tables": len(re.findall(r"<table\b", html or "", re.I)),
        "iframes": _classroom_iframes(html),
        "section_hits": len(CLASSROOM_SECTION_RE.findall(text)),
        "room_hits": len(CLASSROOM_ROOM_RE.findall(text)),
    }


def _classroom_js_hints(html: str):
    """这一页的脚本里到底怎么发请求的：只报事实，供下一轮定位。

    浏览器里点楼栋看不到新请求，说明前端拼地址的写法我们没覆盖到
    （可能是 `freeClassroom/' + action` 这种拼接），所以把页面里
    所有 `/student/...` 路径、所有 freeClassroom 相关标识、以及
    selectionBar 的用法原样抠出来。
    """
    body = html or ""
    paths, names = [], []
    for found in re.finditer(r"/student/[A-Za-z0-9_\-/.]{2,90}", body):
        value = found.group(0).rstrip(".")
        if value.lower().endswith((".js", ".css", ".png", ".jpg", ".gif", ".ico", ".svg")):
            continue
        if value not in paths:
            paths.append(value)
        if len(paths) >= 40:
            break
    for found in re.finditer(r"freeClassroom\s*[/'\"+]\s*([A-Za-z][A-Za-z0-9_]{2,40})", body):
        value = found.group(1)
        if value not in names:
            names.append(value)
        if len(names) >= 40:
            break
    # 地址常常是拼出来的（base + 'queryXxx'），所以再把「像接口名」的字符串也记下来
    for found in re.finditer(r"""['"]([A-Za-z][A-Za-z0-9_]{3,40})['"]""", body):
        value = found.group(1)
        lowered = value.lower()
        if not re.match(r"(query|search|get|load|list|fetch)[A-Z]", value):
            if not any(key in lowered for key in ("classroom", "freeroom", "emptyroom")):
                continue
        if value not in names:
            names.append(value)
        if len(names) >= 40:
            break
    selection = ""
    hit = re.search(r"selectionBar", body)
    if hit:
        start = max(0, hit.start() - 160)
        selection = body[start:hit.start() + 240]
    return {"paths": paths, "names": names, "selection": selection}


def _classroom_absolute(base: str, src: str) -> str:
    """把 iframe 的相对地址补成绝对地址。"""
    src = (src or "").strip()
    if not src:
        return ""
    if src.startswith("http://") or src.startswith("https://"):
        return src
    if src.startswith("//"):
        return "https:" + src
    if src.startswith("/"):
        return base + src
    return base + "/" + src


def _classroom_index_candidates(base: str, sess, diag: dict):
    """固定候选 + 登录后菜单里真实出现的空闲教室入口。"""
    paths = list(CLASSROOM_INDEX_PATHS)
    try:
        found = _discover_paths(base, sess)
    except Exception:
        found = {}
    for path in (found.get("classroom") or []):
        if path not in paths:
            paths.append(path)
    diag["menu_classroom"] = found.get("classroom") or []
    diag["menu_total"] = found.get("link_count", 0)
    return paths


# 同族 URP 的查询地址常见后缀，用来从「页面路径」推「数据接口」
CLASSROOM_SIBLING_SUFFIXES = ("/search", "/today", "/list", "/data", "/query", "/getData", "/ajax")


def _classroom_page_hints(html: str, limit: int = 60):
    """从一个 200 页面里抠线索：标题、页面里出现的 /student/... 路径、表单字段名。

    为什么需要它：我校这个入口返回的是 39KB 的 200 页面，既没有 <form> 也没有表格，
    说明它是 JS 渲染的壳子，真正的数据接口写在它的脚本里。把这些路径捞出来再试一遍，
    比猜参数名靠谱得多；万一还是不行，把 hints 发出来就能直接看到真实路径叫什么。
    """
    hints = {"title": "", "paths": [], "inputs": []}
    if not html:
        return hints

    found = re.search(r"<title>(.*?)</title>", html, re.S | re.I)
    if found:
        hints["title"] = _text_of(found.group(1))[:80]

    seen = []
    for found in re.finditer(r"""(/student/[A-Za-z0-9_\-/.]{2,90})""", html):
        path = found.group(1)
        if path.lower().endswith((".js", ".css", ".png", ".jpg", ".gif", ".ico", ".svg")):
            continue
        if path not in seen:
            seen.append(path)
    hints["paths"] = seen[:limit]

    names = []
    for found in re.finditer(r"""<input[^>]*name=["']([^"']+)["']""", html, re.I):
        if found.group(1) not in names:
            names.append(found.group(1))
    hints["inputs"] = names[:40]
    return hints


def _classroom_sibling_targets(hints: dict, diag: dict):
    """把页面上出现的「教室」相关路径扩展出同族后缀，形成探测清单。

    页面上常见的是 …/freeClassroom/list 这种已经带后缀的地址，先剥掉后缀再拼，
    否则会拼出 …/list/list 这种没用的东西。
    """
    targets = []
    for path in (hints.get("paths") or []):
        low = path.lower()
        if not any(key in low for key in ("classroom", "freeroom", "freeclass", "classroomfree")):
            continue
        root = path.rstrip("/")
        for suffix in CLASSROOM_SIBLING_SUFFIXES:
            if root.lower().endswith(suffix):
                root = root[: -len(suffix)].rstrip("/")
                break
        if not root:
            continue
        if root not in targets:
            targets.append(root.rstrip("/"))
        for suffix in CLASSROOM_SIBLING_SUFFIXES:
            candidate = root + suffix
            if candidate not in targets:
                targets.append(candidate)
    diag["siblings"] = targets[:24]
    return targets[:24]


def _classroom_scripts(html: str, limit: int = 6):
    """从壳子页面里列出它加载的 js 地址（接口路径通常写在这些脚本里）。"""
    out = []
    if not html:
        return out
    for found in re.finditer(r"""<script[^>]*src=["']([^"']+)["']""", html, re.I):
        src = found.group(1).strip()
        if not src or src.startswith("data:"):
            continue
        if src.startswith("//"):
            src = "https:" + src
        if not src.startswith("/") and not src.startswith("http"):
            src = "/" + src.lstrip("./")
        if src not in out:
            out.append(src)
    return out[:limit]


def _classroom_asset(base: str, sess, url: str, referer: str = ""):
    """抓一个静态资源（js）；失败返回空串，绝不抛。"""
    target = url if url.startswith("http") else base + url
    try:
        resp = sess.get(target, headers={"Referer": referer or (base + "/")},
                        timeout=25, allow_redirects=True)
    except Exception:
        return ""
    if getattr(resp, "status_code", 0) != 200:
        return ""
    return resp.text or ""


def _open_classroom_index(base: str, sess, diag: dict):
    """打开空闲教室入口页，尽量把表单信息带回来。

    三轮：
      1. 固定候选 + 登录后菜单里发现的路径
      2. 某页 200 但没有表单（JS 渲染的壳子）时，把页内出现的 /student/... 再试一遍；
         页内没有路径就把它加载的 js 抓下来再捞一遍（接口地址基本都写在脚本里）
      3. 仍不行就返回那一页的线索（hints），人工一眼能看出真实路径

    返回 (form, index_path, page_html)；form 为 None 表示没找到可用表单。
    """
    tried = set()
    first_page = ""
    first_path = ""

    for path in _classroom_index_candidates(base, sess, diag):
        if path in tried:
            continue
        tried.add(path)
        try:
            html = _fetch_page(base, sess, path)
        except RuntimeError as exc:
            if "NEED_CAPTCHA" in str(exc):
                discard_cookies(base)
                _SESSIONS.pop(base, None)
                raise RuntimeError("NEED_CAPTCHA")
            diag["tried"].append({"path": path, "error": str(exc)})
            continue
        form = parse_classroom_form(html)
        diag["tried"].append({
            "path": path,
            "html_len": len(html),
            "tables": len(_html_tables(html)),
            "buildings": len(form.get("buildings") or []),
            "action": form.get("action") or "",
        })
        if form.get("buildings") or form.get("action"):
            return form, path, html
        if not first_page:
            first_page, first_path = html, path

    if not first_page:
        return None, "", ""

    hints = _classroom_page_hints(first_page)
    diag["hints"] = hints

    # 页内没有可用路径时，去它加载的脚本里捞（Vue/JSP 的接口地址都在 js 里）
    if len(hints.get("paths") or []) < 3:
        merged = list(hints.get("paths") or [])
        diag["scripts"] = []
        for src in _classroom_scripts(first_page):
            js = _classroom_asset(base, sess, src, referer=base + first_path)
            if not js:
                diag["scripts"].append({"path": src, "len": 0})
                continue
            extra = _classroom_page_hints(js)
            diag["scripts"].append({"path": src, "len": len(js),
                                    "paths": len(extra.get("paths") or [])})
            for path in (extra.get("paths") or []):
                if path not in merged:
                    merged.append(path)
        hints["paths"] = merged[:120]

    # 只试前 15 条，避免一次请求几十个地址把界面拖死
    for path in (hints.get("paths") or [])[:15]:
        if path in tried:
            continue
        tried.add(path)
        try:
            html = _fetch_page(base, sess, path)
        except RuntimeError as exc:
            if "NEED_CAPTCHA" in str(exc):
                discard_cookies(base)
                _SESSIONS.pop(base, None)
                raise RuntimeError("NEED_CAPTCHA")
            diag["tried"].append({"path": path, "source": "hint", "error": str(exc)})
            continue
        form = parse_classroom_form(html)
        diag["tried"].append({
            "path": path,
            "source": "hint",
            "html_len": len(html),
            "tables": len(_html_tables(html)),
            "buildings": len(form.get("buildings") or []),
            "action": form.get("action") or "",
        })
        if form.get("buildings") or form.get("action"):
            return form, path, html

    return None, first_path, first_page


CLASSROOM_AJAX_PREFIX = "/student/teachingResources/freeClassroom/"
CLASSROOM_AJAX_NAME_RE = re.compile(r"freeClassroom/([A-Za-z][A-Za-z0-9_]{2,40})")
CLASSROOM_AJAX_SKIP = ("today", "index")
CLASSROOM_XQH_RE = re.compile(r"""xqh\s*[=:"'\s]{1,3}([0-9A-Za-z]{1,6})""")
CLASSROOM_BUILDING_NAME_KEYS = ("teachingbuildingname", "jzwmc", "jxlmc", "jxl",
                                "name", "mc", "label", "title", "text")
CLASSROOM_BUILDING_CODE_KEYS = ("teachingbuildingnumber", "jzwbh", "jxldm", "code",
                                "value", "id")
CLASSROOM_ROOM_KEYS = ("jsmc", "jsbh", "roomName", "classroomName", "room", "name")
CLASSROOM_PERIOD_KEYS = ("jc", "jcmc", "period", "section", "jie")
CLASSROOM_CAPACITY_KEYS = ("rl", "zw", "capacity", "rs", "seats", "seatNum")
CLASSROOM_TIME_KEYS = ("jcsj", "time", "sj", "startEnd")


def _classroom_campus(html: str) -> str:
    """页面里的校区号（xqh），默认 02（东区）。"""
    for value in CLASSROOM_XQH_RE.findall(html or ""):
        if value.isdigit():
            return value
    return "02"


def _classroom_ajax_names(text: str):
    """页面/脚本里出现过的 freeClassroom 子接口名。"""
    out = []
    for name in CLASSROOM_AJAX_NAME_RE.findall(text or ""):
        if name.lower() in CLASSROOM_AJAX_SKIP:
            continue
        if name not in out:
            out.append(name)
    return out


def _classroom_script_sources(html: str, limit: int = 8):
    out = []
    for found in re.finditer(r"<script\b([^>]*)>", html or "", re.I):
        src = _attr(found.group(1), "src")
        if src and src not in out:
            out.append(src)
    return out[:limit]


def _classroom_discover(base: str, sess, html: str, diag: dict):
    """找出这一页会调用哪些 freeClassroom 子接口。

    接口地址可能写在页面里，也可能在外部脚本里，两处都捞。
    """
    names = _classroom_ajax_names(html)
    sources = _classroom_script_sources(html)
    diag["script_sources"] = sources
    if len(names) < 3:
        for src in sources:
            url = _classroom_absolute(base, src)
            if not url:
                continue
            try:
                resp = sess.get(url, headers={"Referer": base + CLASSROOM_TODAY_PATH}, timeout=30)
            except Exception:
                continue
            for name in _classroom_ajax_names(resp.text or ""):
                if name not in names:
                    names.append(name)
    diag["ajax_names"] = names
    return names


def _classroom_json(text: str):
    body = (text or "").strip()
    if len(body) < 2 or body[0] not in "[{":
        return None
    try:
        return json.loads(body)
    except Exception:
        return None


def _classroom_walk(value, limit: int = 4000):
    """遍历 JSON，按原顺序吐出所有 dict（结构各版本不同，靠键名匹配更稳）。

    用队列而不是栈：教室里同一节的先后顺序是页面给的，不能因为遍历方式被倒过来。
    """
    queue, out, head = [value], [], 0
    while head < len(queue) and len(out) < limit:
        item = queue[head]
        head += 1
        if isinstance(item, dict):
            out.append(item)
            queue.extend(item.values())
        elif isinstance(item, list):
            queue.extend(item)
    return out


def _classroom_pick(mapping: dict, keys):
    lowered = {}
    for key, value in mapping.items():
        lowered[str(key).lower()] = value
    for key in keys:
        value = lowered.get(key.lower())
        if value not in (None, "", []):
            return value
    return None


def parse_classroom_buildings_json(text: str):
    """解析 queryCodeTeaBuildingList 之类的 JSON 楼栋清单。

    我校真实返回（2026-12-07 抓包）：
      [{"id":{"campusNumber":"02","teachingBuildingNumber":"03"},
        "remark":"","teachingBuildingName":"机械学院楼"}, ...]
    校区号在 id 里，值要一起带上，否则换校区就查不动。
    """
    data = _classroom_json(text)
    if data is None:
        return []
    items, seen = [], set()
    for node in _classroom_walk(data):
        name = _classroom_pick(node, CLASSROOM_BUILDING_NAME_KEYS)
        if not isinstance(name, str):
            continue
        name = name.strip()
        if not name or len(name) > 24 or name in seen:
            continue
        campus, code = "", ""
        nested = node.get("id")
        if isinstance(nested, dict):
            campus = str(_classroom_pick(nested, ("campusnumber", "xqh")) or "").strip()
            code = str(_classroom_pick(nested, ("teachingbuildingnumber", "jzwbh")) or "").strip()
        if not code:
            found = _classroom_pick(node, CLASSROOM_BUILDING_CODE_KEYS)
            if isinstance(found, (str, int, float)):
                code = str(found).strip()
        if not campus:
            campus = str(_classroom_pick(node, ("campusnumber", "xqh")) or "").strip()
        if not name.endswith(CLASSROOM_BUILDING_SUFFIXES) and not (campus and code):
            continue
        seen.add(name)
        value = "%s|%s" % (campus, code) if campus and code else (code or name)
        items.append({"name": name, "value": value, "campus": campus})
    if items:
        return items
    # 兜底：JSON 里就是一堆字符串
    for found in re.finditer(
            r"""["']([\u4e00-\u9fa5A-Za-z0-9]{2,18}(?:教学楼|学院楼|实验室|中心|校区|馆|广场))["']""",
            text or ""):
        name = found.group(1)
        if name in seen:
            continue
        seen.add(name)
        items.append({"name": name, "value": name})
    return items


def parse_classroom_sections_json(text: str):
    """解析空闲教室数据接口：返回 {节次: section}。"""
    data = _classroom_json(text)
    if data is None:
        return {}
    merged, order = {}, []
    for node in _classroom_walk(data):
        room = _classroom_pick(node, CLASSROOM_ROOM_KEYS)
        period = _classroom_pick(node, CLASSROOM_PERIOD_KEYS)
        if not isinstance(room, str) or period is None:
            continue
        room = room.strip().upper()
        if len(room) < 3 or not any(ch.isdigit() for ch in room):
            continue
        try:
            index = int(str(period).split(",")[0].split("-")[0].strip())
        except Exception:
            continue
        if index <= 0 or index > 20:
            continue
        capacity = _classroom_pick(node, CLASSROOM_CAPACITY_KEYS)
        try:
            seats = int(float(str(capacity))) if capacity is not None else 0
        except Exception:
            seats = 0
        time_value = _classroom_pick(node, CLASSROOM_TIME_KEYS)
        time_text = time_value.strip() if isinstance(time_value, str) else ""
        if index not in merged:
            merged[index] = {"label": "第%d节" % index, "period": index,
                             "time": time_text, "rooms": [], "_seen": set()}
            order.append(index)
        if time_text and not merged[index]["time"]:
            merged[index]["time"] = time_text
        if room in merged[index]["_seen"]:
            continue
        merged[index]["_seen"].add(room)
        merged[index]["rooms"].append({"room": room, "capacity": seats})
    cleaned = {}
    for index in order:
        item = dict(merged[index])
        item.pop("_seen", None)
        if item["rooms"]:
            cleaned[index] = item
    return cleaned


def _classroom_split_building(building: str):
    """楼栋参数可能是 "02|03"（校区号|楼号）；只有楼号也能用。"""
    raw = (building or "").strip()
    if "|" in raw:
        campus, _, code = raw.partition("|")
        return campus.strip(), code.strip()
    return "", raw


def _classroom_json_get(base: str, sess, name: str, params: dict):
    url = base + CLASSROOM_AJAX_PREFIX + name
    headers = {
        "Referer": base + CLASSROOM_TODAY_PATH,
        "Accept": "application/json, text/javascript, */*; q=0.01",
        "X-Requested-With": "XMLHttpRequest",
    }
    return sess.get(url, params=params or None, headers=headers,
                    timeout=30, allow_redirects=True)


def _classroom_open_page(base: str, sess, diag: dict) -> str:
    """打开 today 页（外壳页），顺便确认会话还有效。"""
    resp = sess.get(base + CLASSROOM_TODAY_PATH, headers={"Referer": base + "/index"},
                    timeout=30, allow_redirects=True)
    body = resp.text or ""
    final = (getattr(resp, "url", "") or "").lower()
    if any(key in final for key in ("/login", "gotologin")) or _looks_like_login(body):
        discard_cookies(base)
        _SESSIONS.pop(base, None)
        raise RuntimeError("NEED_CAPTCHA")
    diag["page"] = {"status": getattr(resp, "status_code", 0), "len": len(body)}
    return body


def classroom_buildings(base_url: str = ""):
    """教学楼清单：优先问 JSON 接口，退而解析页面。

    返回 {"ok","index","buildings":[{"name","value"}],"source","diag"}
    """
    base = _norm_base(base_url)
    sess = ensure_session(base)
    diag = {}
    try:
        html = _classroom_open_page(base, sess, diag)
    except RuntimeError as exc:
        if "NEED_CAPTCHA" in str(exc):
            raise RuntimeError("NEED_CAPTCHA")
        return json.dumps({
            "ok": False, "buildings": [], "index": CLASSROOM_TODAY_PATH,
            "note": "打不开空闲教室页：%s" % exc, "diag": diag,
        }, ensure_ascii=False)

    campus = _classroom_campus(html)
    diag["xqh"] = campus
    names = _classroom_discover(base, sess, html, diag)
    buildings, source = [], "page"
    # 只做东区(02)、西区(01)：北区(03)与师范大学校区(04)按用户要求先不做。
    campuses = [campus] + [c for c in ("02", "01") if c != campus]
    for name in names:
        if "building" not in name.lower():
            continue
        for code in campuses:
            try:
                resp = _classroom_json_get(base, sess, name, {"xqh": code})
            except Exception as exc:
                diag.setdefault("building_tries", []).append(
                    {"endpoint": name, "xqh": code,
                     "error": "%s: %s" % (type(exc).__name__, exc)})
                continue
            items = parse_classroom_buildings_json(resp.text or "")
            diag.setdefault("building_tries", []).append(
                {"endpoint": name, "xqh": code,
                 "status": getattr(resp, "status_code", 0),
                 "len": len(resp.text or ""), "count": len(items),
                 "snippet": (resp.text or "")[:200]})
            for item in items:
                if item["name"] not in {known["name"] for known in buildings}:
                    buildings.append(item)
        if buildings:
            source = name
            break
    if not buildings:
        buildings = parse_classroom_buildings(html)
    _save_cookies(sess, base)
    return json.dumps({
        "ok": True, "index": CLASSROOM_TODAY_PATH, "buildings": buildings,
        "source": source, "sections": 0, "html_len": len(html), "diag": diag,
    }, ensure_ascii=False)


def _classroom_future_page(base, sess, path, payload, diag):
    """先按真实HAR初始化校区，再读取日期页；首次500仅恢复一次。"""
    headers = {"Referer": base + CLASSROOM_TODAY_PATH}

    def initialize(stage):
        response = sess.post(base + CLASSROOM_TODAY_PATH, data=payload,
                             headers=headers, timeout=30, allow_redirects=True)
        diag.setdefault("page_tries", []).append({"stage": stage, "path": CLASSROOM_TODAY_PATH,
            "status": response.status_code, "len": len(response.text or "")})
        response.raise_for_status()
        if _looks_like_login(response.text or "") or any(
                key in (getattr(response, "url", "") or "").lower() for key in ("/login", "gotologin")):
            discard_cookies(base)
            _SESSIONS.pop(base, None)
            raise RuntimeError("NEED_CAPTCHA")
        fields = {_attr(tag, "id"): _attr(tag, "value")
                  for tag in re.findall(r"<input\b[^>]*>", response.text or "", re.I)}
        campus, _, code = payload["position"].partition("_")
        if fields.get("xqh") != campus or fields.get("jxlh") != ("" if code == "n" else code):
            raise ValueError("校区初始化返回的校区或教学楼与请求不一致")

    if path.endswith(("/tomrrowDate", "/afTomrrowDate")):
        initialize("initialize")
    for attempt in range(2):
        response = sess.get(base + path, headers=headers, timeout=30, allow_redirects=True)
        diag.setdefault("page_tries", []).append({"stage": "query" if attempt == 0 else "retry", "path": path,
            "status": response.status_code, "len": len(response.text or "")})
        if response.status_code != 500 or attempt == 1:
            return response
        initialize("recover")


def _classroom_search_page(text, page, campus, page_size=10):
    data = json.loads(text)[0]
    total = data["pageContext"]["totalCount"]
    records = data["records"]
    if (type(total) is not int or total < 0 or data["pageNum"] != page
            or data["pageSize"] != page_size or page > max(1, (total + page_size - 1) // page_size)
            or not isinstance(records, list)
            or len(records) != min(page_size, max(0, total - (page - 1) * page_size))):
        raise ValueError("教务返回的分页信息不一致")
    identities = set()
    for record in records:
        identity = tuple(record["id"][key] for key in
                         ("campusNumber", "teachingBuildingNumber", "classroomNumber"))
        capacity = record["classNumberOfSeats"]
        if (identity in identities or identity[0] != campus or not record["classroomName"]
                or not record["teachingBuildingName"]
                or (capacity is not None and (type(capacity) is not int or capacity < 0))):
            raise ValueError("教室记录的标识、名称或容量无效")
        identities.add(identity)
    return records, total


def _classroom_building(record):
    campus = record["id"]["campusNumber"]
    code = record["id"]["teachingBuildingNumber"]
    return {"name": record["teachingBuildingName"], "value": campus + "|" + code, "campus": campus}


def _fetch_custom_classroom(base, sess, date, period, week, page, building, diag,
                            config=None, include_options=True):
    """自定义页面按教学周与星期/节次查询，保留真实分页。"""
    path = "/student/teachingResources/freeClassroomQuery/custom"
    payload = {"weeks": str(week), "executiveEducationPlanNumber": "",
               "codeCampusListNumber": "02", "wSection": "",
               "pageNum": page, "pageSize": 10}
    try:
        campus, code = _classroom_split_building(building)
        if campus not in ("", "02"):
            raise ValueError("自选查询目前只支持东区")
        if code:
            payload["teaNum"] = code
        target = CalendarDate.fromisoformat(date)
        payload["wSection"] = "%d/%d" % (target.isoweekday(), period)
        if week < 1 or page < 1 or not 1 <= period <= 10:
            raise ValueError("查询周次或节次无效，请检查课表学期设置")
        if config is None:
            response = _classroom_future_page(base, sess, path,
                {"position": "02_n", "xqm": "东区"}, diag)
            response.raise_for_status()
            if _looks_like_login(response.text or ""):
                raise RuntimeError("NEED_CAPTCHA")
            match = re.search(r"var\s+secobj\s*=\s*eval\('([^']+)'\)", response.text or "")
            if not match:
                raise ValueError("自定义查询页面缺少学期节次配置")
            configuration = match.group(1).strip()
            if configuration.startswith("(") and configuration.endswith(")"):
                configuration = configuration[1:-1]
            config = json.loads(configuration)[0]
        diag["custom_config"] = config
        if week > config["xqzs"] or period > config["tjc"]:
            raise ValueError("所选教学周或节次超出教务当前学期范围")
        path = "/student/teachingResources/freeClassroomQuery/search"
        response = sess.post(base + path, data=payload,
            headers={"Referer": base + "/student/teachingResources/freeClassroomQuery/custom",
                     "X-Requested-With": "XMLHttpRequest"}, timeout=30, allow_redirects=True)
        diag["search"] = {"status": response.status_code, "len": len(response.text or "")}
        response.raise_for_status()
        if _looks_like_login(response.text or ""):
            raise RuntimeError("NEED_CAPTCHA")
        records, total = _classroom_search_page(response.text, page, "02")
        rooms, buildings = [], {}
        for record in records:
            info = _classroom_building(record)
            if code and record["id"]["teachingBuildingNumber"] != code:
                raise ValueError("教务返回的教学楼与筛选条件不一致")
            buildings[info["value"]] = info
            rooms.append({"room": record["classroomName"], "room_number": record["id"]["classroomNumber"],
                          "capacity": record["classNumberOfSeats"],
                          "building": info["value"], "building_name": info["name"], "campus": "02"})
        options = list(buildings.values())
        if include_options:
            try:
                listing = _classroom_json_get(base, sess, "queryCodeTeaBuildingList", {"xqh": "02"})
                listing.raise_for_status()
                options = [item for item in parse_classroom_buildings_json(listing.text or "")
                           if item.get("campus") == "02"]
                if not options:
                    raise ValueError("楼栋列表解析失败")
            except Exception as exc:
                options = list(buildings.values())
                diag["building_error"] = str(exc)
        _save_cookies(sess, base)
        return json.dumps({"ok": True, "index": path, "payload": payload, "diag": diag,
            "date": date, "buildings": options, "sections": [{"period": period, "label": "第%d节" % period,
                                         "time": "", "rooms": rooms}],
            "page": page, "page_size": 10, "total_count": total,
            "note": ("教学楼列表加载失败：" + diag["building_error"] if "building_error" in diag
                     else ("" if records else "教务返回该条件下没有空闲教室"))}, ensure_ascii=False)
    except Exception as exc:
        if "NEED_CAPTCHA" in str(exc):
            discard_cookies(base)
            _SESSIONS.pop(base, None)
            raise RuntimeError("NEED_CAPTCHA")
        return json.dumps({"ok": False, "index": path, "payload": payload, "diag": diag,
                           "note": "自选查询失败：%s: %s" % (type(exc).__name__, exc)}, ensure_ascii=False)


_CLASSROOM_CATALOG = None


def _classroom_catalog():
    """内置真实UI目录，只用于名称归属，不能作为空闲状态来源。"""
    global _CLASSROOM_CATALOG
    if _CLASSROOM_CATALOG is None:
        with open(os.path.join(os.path.dirname(__file__), "classroom_catalog.json"), encoding="utf-8") as file:
            catalog = json.load(file)
        index = {}
        for room in catalog["rooms"]:
            index.setdefault((room["campus"], room["room"]), []).append(room)
        buildings = [item for item in catalog["buildings"] if item["value"] not in ("01|100", "02|200")]
        _CLASSROOM_CATALOG = (buildings, index)
    return _CLASSROOM_CATALOG


def _classroom_assign_catalog(sections, campus):
    _, index = _classroom_catalog()
    excluded = set()
    def normalized_capacity(value):
        return None if value in (None, 0) else value
    for section in sections:
        rooms = []
        for room in section["rooms"]:
            original = index.get((campus, room["room"]), [])
            if original and all(candidate["building"] in ("01|100", "02|200") for candidate in original):
                continue
            candidates = [candidate for candidate in original
                          if normalized_capacity(room["capacity"]) in
                          [normalized_capacity(value) for value in
                           [candidate["capacity"]] + candidate.get("capacity_aliases", [])]]
            # 同楼同名同容量的目录重复只保留一条，不跨楼任意选第一条。
            candidates = list({(candidate["building"], normalized_capacity(candidate["capacity"])): candidate
                               for candidate in candidates}.values())
            if len(candidates) != 1:
                if candidates:
                    # 目录中各楼栋记录都保留；综合响应不能区分时保留原始记录待确认。
                    label = "场地归属待确认" if all(candidate["building_name"].endswith("运动场")
                        for candidate in candidates) else "教室归属待确认"
                    rooms.append(dict(room, building="", building_name=label, campus=campus))
                else:
                    excluded.add(room["room"])
                continue
            candidate = candidates[0]
            rooms.append(dict(room, building=candidate["building"],
                building_name=candidate["building_name"], campus=campus))
        unique = {}
        pending = []
        for room in rooms:
            if not room["building"]:
                pending.append(room)
            else:
                unique.setdefault((room["building"], room["room"], normalized_capacity(room["capacity"])), room)
        section["rooms"] = list(unique.values()) + pending
    return len(excluded)


def fetch_free_classroom(base_url: str = "", building: str = "", date: str = "", period: int = 0,
                         week: int = 0, page: int = 1, local_filter: bool = False):
    """按真实 HAR 查询今天、后续两天或自选教学周与节次。"""
    base = _norm_base(base_url)
    diag = {}
    today = CalendarDate.today()
    tomorrow = (today + timedelta(days=1)).isoformat()
    after = (today + timedelta(days=2)).isoformat()
    is_future = date in (tomorrow, after)
    if period:
        if week < 1:
            return json.dumps({"ok": False, "note": "无法匹配教学周，请检查课表学期起始日"}, ensure_ascii=False)
        return _fetch_custom_classroom(base, ensure_session(base), date, period, week, page, building, diag)
    if date and date not in (today.isoformat(), tomorrow, after):
        return json.dumps({"ok": False, "date": date,
                           "note": "请选择自选查询并选择节次"}, ensure_ascii=False)
    campus, code = _classroom_split_building(building)
    campus = campus or "02"
    if campus not in ("02", "01") or (code and not re.fullmatch(r"[\w-]+", code)):
        return json.dumps({"ok": False, "note": "教学楼编号无效，请重新选择教学楼"}, ensure_ascii=False)
    payload = {"position": campus + "_" + (code or "n"),
               "xqm": {"02": "东区", "01": "西区"}[campus]}
    sess = ensure_session(base)
    path = CLASSROOM_TODAY_PATH
    if is_future:
        path = "/student/teachingResources/freeClassroomQuery/" + (
            "tomrrowDate" if date == tomorrow else "afTomrrowDate")
    try:
        headers = {"Referer": base + CLASSROOM_TODAY_PATH}
        if is_future:
            resp = _classroom_future_page(base, sess, path, payload, diag)
        else:
            resp = sess.post(base + path, data=payload, headers=headers,
                             timeout=30, allow_redirects=True)
        body = resp.text or ""
        final = (getattr(resp, "url", "") or "").lower()
        if any(key in final for key in ("/login", "gotologin")) or _looks_like_login(body):
            discard_cookies(base)
            _SESSIONS.pop(base, None)
            raise RuntimeError("NEED_CAPTCHA")
        diag["page"] = {"status": resp.status_code, "len": len(body)}
        resp.raise_for_status()
        if is_future and (getattr(resp, "url", "") or "").split("?", 1)[0] != base + path:
            raise ValueError("日期查询被重定向到其他页面")
        fields = {}
        for tag in re.findall(r"<input\b[^>]*>", body, re.I):
            fields[_attr(tag, "id")] = _attr(tag, "value")
        if fields.get("xqh") != campus or fields.get("jxlh") != code:
            raise ValueError("页面返回的校区或教学楼与请求不一致")
        parsed = parse_classroom_today_html(body)
        diag["parsed"] = {"recognized": parsed.get("recognized", False),
                          "sections": len(parsed["sections"]),
                          "rooms": sum(len(section["rooms"]) for section in parsed["sections"])}
        if not parsed["sections"] and not parsed.get("recognized"):
            raise ValueError("页面没有可识别的节次数据")
        buildings = []
        building_errors = []
        # 明天的楼栋筛选尚未打通，不请求界面用不到的列表。
        if local_filter:
            buildings = [dict(item) for item in _classroom_catalog()[0] if item["campus"] == campus]
        for campus_code in (() if local_filter else ((campus,) if is_future else ("02", "01"))):
            entry = {"endpoint": "queryCodeTeaBuildingList", "xqh": campus_code}
            try:
                listing = _classroom_json_get(base, sess, "queryCodeTeaBuildingList", {"xqh": campus_code})
                entry["status"] = listing.status_code
                listing.raise_for_status()
                items = parse_classroom_buildings_json(listing.text or "")
                if not items:
                    raise ValueError("教学楼列表解析失败")
                buildings.extend(item for item in items if item.get("campus") == campus_code)
                entry["count"] = len(items)
            except Exception as exc:
                entry["error"] = "%s: %s" % (type(exc).__name__, exc)
                building_errors.append("校区 %s：%s" % (campus_code, entry["error"]))
            diag.setdefault("building_tries", []).append(entry)
        notes = []
        if not parsed["sections"]:
            notes.append("教务页面未返回可查询节次")
        if is_future and not code and not local_filter:
            # 整校区HTML没有楼栋身份，同节同名记录不能合并成同一教室。
            ambiguous = set()
            for section in parsed["sections"]:
                seen = set()
                for room in section["rooms"]:
                    name = room["room"]
                    if name in seen:
                        ambiguous.add(name)
                    seen.add(name)
            if ambiguous:
                for section in parsed["sections"]:
                    section["rooms"] = [room for room in section["rooms"] if room["room"] not in ambiguous]
                diag["ambiguous_names_removed"] = len(ambiguous)
                notes.append("结果不完整：已排除%d个缺少楼栋标识的同名教室或场地" % len(ambiguous))
        if local_filter:
            excluded = _classroom_assign_catalog(parsed["sections"], campus)
            diag["catalog_excluded_names"] = excluded
            if excluded:
                notes.append("结果不完整：%d个名称归属不明、重名或容量变化，未参与楼栋筛选" % excluded)
        if building_errors:
            notes.append("教学楼列表加载失败（%s）" % "；".join(building_errors))
        current = next((item["name"] for item in buildings
                        if item["value"] == campus + "|" + code), "")
        if code:
            for section in parsed["sections"]:
                for room in section["rooms"]:
                    room.update(building=campus + "|" + code,
                                building_name=current or code, campus=campus)
        _save_cookies(sess, base)
        return json.dumps({
            "ok": True, "index": path, "endpoint": "page-get" if is_future else "page-post",
            "date": date, "building": building, "buildings": buildings,
            "sections": parsed["sections"], "current": current,
            "note": "；".join(notes),
            "payload": payload, "diag": diag,
        }, ensure_ascii=False)
    except RuntimeError as exc:
        if "NEED_CAPTCHA" in str(exc):
            raise
        note = str(exc)
    except Exception as exc:
        note = "%s: %s" % (type(exc).__name__, exc)
    return json.dumps({"ok": False, "note": "空闲教室查询失败：" + note,
                       "index": path, "payload": payload, "diag": diag}, ensure_ascii=False)



def _fetch_classroom_selection(base, building, date, periods, week, term, context=None):
    """真实浏览器证据：明确学期，多节次一次提交；分页完整后才返回成功。"""
    path = "/student/teachingResources/freeClassroomQuery/custom"
    diag, payload = {}, {}
    try:
        campus, code = _classroom_split_building(building)
        if campus not in ("01", "02"):
            raise ValueError("请选择东区或西区")
        chosen = [int(value) for value in periods.split(",")]
        if not chosen or len(set(chosen)) != len(chosen) or any(p < 1 or p > 10 for p in chosen):
            raise ValueError("请选择第一节至第十节，不能重复")
        chosen.sort()
        target = CalendarDate.fromisoformat(date)
        sess = context.get("session") if context else None
        if sess is None:
            sess = ensure_session(base)

        def check(response):
            if _looks_like_login(response.text or "") or any(
                    value in (getattr(response, "url", "") or "").lower()
                    for value in ("/login", "gotologin")):
                raise RuntimeError("NEED_CAPTCHA")
            response.raise_for_status()

        html = context.get("html") if context else None
        if html is None:
            response = sess.get(base + path, timeout=30, allow_redirects=True)
            check(response)
            html = response.text or ""
            if context is not None:
                context.update(session=sess, html=html)
        term_select = re.search(r'<select\b[^>]*id=["\']executiveEducationPlanNumber["\'][^>]*>(.*?)</select>', html, re.I | re.S)
        options = re.findall(r'<option\b[^>]*>', term_select.group(1), re.I) if term_select else []
        if not term or term not in {_attr(tag, "value") for tag in options}:
            raise ValueError("课表学期不在教务可选学期中，请先同步对应学期课表")
        week_list = re.search(r'<[ou]l\b[^>]*id=["\']test-drag["\'][^>]*>(.*?)</[ou]l>', html, re.I | re.S)
        weeks = {int(_text_of(item)) for item in re.findall(r'<li\b[^>]*>(.*?)</li>', week_list.group(1), re.I | re.S)
                 if _text_of(item).isdigit()} if week_list else set()
        if week not in weeks:
            raise ValueError("所选日期的教学周超出教务页面可选范围，请检查课表学期起始日")
        payload = {"weeks": str(week), "executiveEducationPlanNumber": term,
                   "codeCampusListNumber": campus,
                   "wSection": ",".join("%d/%d" % (target.isoweekday(), p) for p in chosen),
                   "pageNum": 1, "pageSize": 50}
        if code:
            payload["teaNum"] = code
        path = "/student/teachingResources/freeClassroomQuery/search"
        all_records, identities, expected_total = [], set(), None
        page_number = 1
        while True:
            payload["pageNum"] = page_number
            response = sess.post(base + path, data=payload,
                headers={"Referer": base + "/student/teachingResources/freeClassroomQuery/custom",
                         "X-Requested-With": "XMLHttpRequest"}, timeout=30, allow_redirects=True)
            check(response)
            records, total = _classroom_search_page(response.text, page_number, campus, 50)
            diag.setdefault("pages", []).append({"page": page_number, "status": response.status_code,
                                                  "records": len(records), "total": total})
            if expected_total is None:
                expected_total = total
            if total != expected_total or total > 5000:
                raise ValueError("查询期间总数变化或超出处理范围，请刷新重试")
            for record in records:
                identity = tuple(record["id"][key] for key in
                                 ("campusNumber", "teachingBuildingNumber", "classroomNumber"))
                if identity in identities or (code and identity[1] != code):
                    raise ValueError("教务分页重复或返回了其他教学楼，不能展示不完整结果")
                identities.add(identity)
            all_records.extend(records)
            if len(all_records) == total:
                break
            page_number += 1
        rooms, buildings, room_keys = [], {}, set()
        for record in all_records:
            info = _classroom_building(record)
            if info["value"] in ("01|100", "02|200"):
                continue
            buildings[info["value"]] = info
            room_key = (info["value"], record["classroomName"], record["classNumberOfSeats"] or 0)
            if room_key in room_keys:
                continue
            room_keys.add(room_key)
            rooms.append({"room": record["classroomName"], "room_number": record["id"]["classroomNumber"],
                          "capacity": record["classNumberOfSeats"], "building": info["value"],
                          "building_name": info["name"], "campus": campus})
        # 目录仅提供楼栋选项；自选结果的归属直接使用本次响应中的真实标识。
        catalog_buildings, _ = _classroom_catalog()
        for info in catalog_buildings:
            if info["campus"] == campus:
                buildings.setdefault(info["value"], info)
        if context is None:
            _save_cookies(sess, base)
        return json.dumps({"ok": True, "index": path, "date": date, "payload": payload, "diag": diag,
            "buildings": list(buildings.values()),
            "sections": [{"period": p, "label": "第%d节" % p, "time": "", "rooms": rooms} for p in chosen],
            "total_count": len(rooms), "note": "" if rooms else "教务返回所选节次没有同时空闲的教室"}, ensure_ascii=False)
    except Exception as exc:
        if "NEED_CAPTCHA" in str(exc):
            discard_cookies(base)
            _SESSIONS.pop(base, None)
            raise RuntimeError("NEED_CAPTCHA")
        return json.dumps({"ok": False, "index": path, "payload": payload, "diag": diag,
                           "note": "自选查询失败：%s: %s" % (type(exc).__name__, exc)}, ensure_ascii=False)



def _fetch_classroom_day(base, building, date, week, term):
    """明确学期获取十个单节整校区结果，全部成功后才交付全天快照。"""
    context, sections, buildings, canonical, diag = {}, [], {}, {}, []
    for period in range(1, 11):
        result = json.loads(_fetch_classroom_selection(base, building, date, str(period), week, term, context))
        if not result.get("ok"):
            return json.dumps({"ok": False, "date": date, "diag": {"completed": diag, "failed": result.get("diag", {})},
                "note": "全天查询第%d节失败：%s" % (period, result.get("note", "未知失败"))}, ensure_ascii=False)
        # 不把请求节次补成空表；缺失或错节次是失败，不可解释为没有空闲教室。
        if len(result["sections"]) != 1 or result["sections"][0]["period"] != period:
            return json.dumps({"ok": False, "note": "全天查询返回的节次与请求不一致"}, ensure_ascii=False)
        for room in result["sections"][0]["rooms"]:
            key = (room["building"], room["room"], room["capacity"] or 0)
            room["room_number"] = canonical.setdefault(key, room["room_number"])
        sections.extend(result["sections"])
        buildings.update({item["value"]: item for item in result["buildings"]})
        diag.append({"period": period, "pages": result["diag"]["pages"]})
    _save_cookies(context["session"], base)
    return json.dumps({"ok": True, "date": date, "sections": sections, "buildings": list(buildings.values()),
                       "diag": {"periods": diag}, "note": ""}, ensure_ascii=False)


def fetch_free_classroom_json(base_url: str = "", building: str = "", date: str = "", period: int = 0,
                              week: int = 0, page: int = 1, local_filter: bool = False,
                              periods: str = "", term: str = "", full_day: bool = False):
    """供桥接层使用的 JSON 字符串出口，保留既有调用入口。"""
    if local_filter:
        campus, _ = _classroom_split_building(building)
        building = (campus or "02") + "|"
    if full_day:
        return _fetch_classroom_day(_norm_base(base_url), building, date, week, term)
    if periods:
        return _fetch_classroom_selection(_norm_base(base_url), building, date, periods, week, term)
    if period:
        return json.dumps({"ok": False,
            "note": "该查询的周次与节次筛选尚未验证有效，已暂停展示空闲状态，等待真实筛选响应确认",
            "date": date, "building": building}, ensure_ascii=False)
    return fetch_free_classroom(base_url, building, date, period, week, page, local_filter)


def ocr_status_json() -> str:
    """ocr_status() 的 JSON 字符串版本。"""
    try:
        return _uj.dump(ocr_status())
    except Exception as exc:
        return _uj.dump({"ok": False, "reachable": False,
                         "healthErr": "%s: %s" % (type(exc).__name__, exc)})


def server_config_json(base_url: str = "") -> str:
    """server_config() 的 JSON 字符串版本。"""
    try:
        return _uj.dump(server_config(base_url))
    except Exception as exc:
        return _uj.dump({"error": "%s: %s" % (type(exc).__name__, exc)})


def probe_server_json(base_url: str = "") -> str:
    """probe_server() 的 JSON 字符串版本。"""
    try:
        return _uj.dump(probe_server(base_url))
    except Exception as exc:
        return _uj.dump({"ok": False, "ms": -1,
                         "error": "%s: %s" % (type(exc).__name__, exc)})


def login_auto_json(base_url: str = "", account: str = "", password: str = "",
                    max_try: int = 5, min_conf: float = 0.0) -> str:
    """login_auto() 的 JSON 字符串版本（不含 last_image 二进制）。"""
    try:
        r = login_auto(base_url, account, password, max_try, min_conf)
        # 去掉 bytes 字段，otherwise json 会变成很长一串 base64 或直接失败
        r = {k: v for k, v in r.items() if k != "last_image"}
        return _uj.dump(r)
    except Exception as exc:
        return _uj.dump({"ok": False, "need_manual": True,
                         "reason": "%s: %s" % (type(exc).__name__, exc),
                         "attempts": 0, "guesses": []})
