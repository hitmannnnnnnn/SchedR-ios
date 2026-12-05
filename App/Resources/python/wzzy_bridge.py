"""梧州职业学院 KINGOSOFT 教务桥接层（Chaquopy 调用入口）。

协议（全部经真实抓包 + 逐字节验证）：
  1. GET  /wzzyjw/cas/login.action                     → 页面注入 _sessionid（32位大写hex）
  2. GET  /wzzyjw/frame/homepage?method=getTempDeskey  → 23位数字临时密钥
  3. GET  /wzzyjw/frame/homepage?method=getTempNowtime → "YYYY-MM-DD HH:MM:SS"
  4. POST /wzzyjw/cas/logon.action                     → {"status":"200"} 即成功
  5. GET  result 里的 homes.action?v=...               → 关键！不访问这步教务身份仍是 guest
  6. POST /wzzyjw/frame/desk/showLessonScheduleDetail.action
          weeks=<周次,空=全学期>  xnxq=<2026,0>        → 课表 HTML（UTF-8，非 GBK）

加密：金智 strEnc 是魔改 DES（非标准 DES-ECB），Python 库算不出来。
      本模块用纯 Python 移植（见 kingo_des.py），已与 JS 原版逐位比对通过：
        strEnc("test","12345678") == "7959CD6FCD066623"

课表单元格：`课程名 教师(周次 教室)`，一格可多门课，换行分隔。
坑：行结构不统一 —— 9 列行含"上午/下午/晚上"，8 列行没有，
    必须定位"节次"单元格再算偏移，不能假设固定列号。

调课语义：
  skzs 为单周值（如 "14"）→ 一次性调课/补课，isOneOff=True
  skzs 为区间（如 "13-18"）→ 常规排课

对外接口（Kotlin 侧调用）：
  configure(cookie_dir)                                 会话落盘目录
  login(account, password) -> str(JSON)                 登录并返回学生信息
  fetch_schedule(account, password, week, cookie_dir) -> str(JSON)
  diff_schedules(old_json, new_json) -> str(JSON)       两次快照差异（调课推断）
  session_alive() -> bool
"""

import json
import os
import re
import time

import requests

try:
    import kingo_des as _des
except Exception:
    _des = None

# 默认服务器（梧州职业学院）。用户可在设置里填自己的 baseUrl 覆盖。
DEFAULT_BASE = "http://222.217.195.24:805/wzzyjw"
BASE = DEFAULT_BASE
ROOT = "http://222.217.195.24:805"
UA = ("Mozilla/5.0 (Linux; Android 15; BKQ-AN10) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36")

# 真实作息：40 分钟/节（来源：喜鹊 App sksj/addSksj 上报数据，非推测）
SECTION_TIME = {
    1: ("08:00", "08:40"), 2: ("08:50", "09:30"),
    3: ("09:50", "10:30"), 4: ("10:40", "11:20"),
    5: ("11:30", "12:10"),
    6: ("14:30", "15:10"), 7: ("15:20", "16:00"),
    8: ("16:10", "16:50"), 9: ("17:00", "17:40"),
    10: ("18:45", "19:25"), 11: ("19:35", "20:15"),
    12: ("20:25", "21:05"), 13: ("21:15", "21:55"),
}

# 第 1 周周一：由喜鹊记录 rq↔zc 双点反推（09-14↔zc03、2027-01-01↔zc18 均指向此日）
TERM_FIRST_MONDAY = "2026-08-31"

_SESSION = {}
_COOKIE_DIR = ""


# ── 会话持久化 ───────────────────────────────────────────────────────────
def configure(cookie_dir: str, base_url: str = ""):
    """由 Kotlin 侧启动时注入会话目录（通常 files/wzzy）与自定义服务器地址。

    base_url 允许用户覆盖默认的梧州服务器（同一套金智系统的其他学校也能用）。
    """
    global _COOKIE_DIR, BASE, ROOT
    _COOKIE_DIR = cookie_dir or ""
    b = (base_url or "").strip()
    if b:
        if not b.startswith("http"):
            b = "http://" + b
        b = b.rstrip("/")
        # 容错：用户可能只填根地址，这里补上 /wzzyjw
        if not b.endswith("/wzzyjw") and "/wzzyjw" not in b:
            b = b + "/wzzyjw"
        BASE = b
        ROOT = b[: -len("/wzzyjw")] if b.endswith("/wzzyjw") else b
    if _COOKIE_DIR:
        try:
            os.makedirs(_COOKIE_DIR, exist_ok=True)
        except Exception:
            pass


def _cookie_path():
    """按服务器地址分文件存会话。

    ★ 为什么不能只存一份
      天津、梧州是两套完全不同的 cookie（不同的域、不同的 JSESSIONID），
      共用 session.json 的结果就是「谁最后登录谁覆盖」：
      冷启动时拿着另一所学校的 cookie 去探测，必然被判成未登录，
      于是又要重新输密码 —— 而这恰好是「切来切去要重登」的一半原因。
    """
    if not _COOKIE_DIR:
        return ""
    try:
        import hashlib
        tag = "_" + hashlib.md5((BASE or "").encode("utf-8")).hexdigest()[:10]
    except Exception:
        tag = ""
    return os.path.join(_COOKIE_DIR, "session%s.json" % tag)


def _save_cookies(sess):
    p = _cookie_path()
    if not p:
        return
    try:
        data = {
            "cookies": requests.utils.dict_from_cookiejar(sess.cookies),
            "ts": int(time.time()),
        }
        with open(p, "w", encoding="utf-8") as f:
            json.dump(data, f)
    except Exception:
        pass


def _load_cookies(sess) -> bool:
    p = _cookie_path()
    if not p or not os.path.exists(p):
        return False
    try:
        with open(p, encoding="utf-8") as f:
            data = json.load(f)
        ck = data.get("cookies") or {}
        if not ck:
            return False
        sess.cookies.update(ck)
        return True
    except Exception:
        return False


def _is_net_err(e) -> bool:
    """超时 / 连接中断 / 读到一半断流，都属于「可以重试一次」的网络问题，
    与「密码错」有本质区别：重试不会累加学校的密码错误次数。"""
    t = str(e).lower()
    return isinstance(e, TimeoutError) or any(
        k in t for k in ("timed out", "timeout", "incompleteread",
                         "connection aborted", "connection reset",
                         "remotedisconnected", "chunked")
    )


def _friendly(e) -> str:
    """把 requests 的英文异常翻成一句能看懂的话。"""
    t = str(e)
    low = t.lower()
    if "timed out" in low or "timeout" in low:
        return "连接梧州教务超时（服务器没有响应），请稍后重试"
    if "incompleteread" in low:
        return "梧州教务响应被中断（只读到一部分数据），请稍后重试"
    if "remote end closed" in low or "remotedisconnected" in low:
        return "梧州教务主动断开了连接，请稍后重试"
    if "connection aborted" in low or "connection reset" in low:
        return "网络连接被中断，请稍后重试"
    return t


def _try(fn, tries: int = 2, delay: float = 0.8):
    """网络类失败重试一次；非网络错误（例如密码错）立刻抛出，不重试。"""
    last = None
    for i in range(tries):
        try:
            return fn()
        except Exception as e:  # noqa: BLE001
            last = e
            if i == tries - 1 or not _is_net_err(e):
                raise
            time.sleep(delay)
    raise last


def _err_msg(e) -> str:
    """把异常转成给人看的文案，已有的「登录失败：」前缀不再叠第二层。"""
    msg = _friendly(e)
    return msg if msg.startswith("登录失败：") else "登录失败：" + msg


def _new_session():
    s = requests.Session()
    s.headers.update({"User-Agent": UA})
    return s


# ── 签名 ─────────────────────────────────────────────────────────────────
def _md5(text: str) -> str:
    import hashlib
    return hashlib.md5(text.encode("utf-8")).hexdigest()


def _b64(text: str) -> str:
    import base64
    return base64.b64encode(text.encode("utf-8")).decode()


def _build_body(user: str, pwd: str, deskey: str, ts: str, sid: str) -> str:
    """生成 logon.action 的完整 form body。

    username = base64(学号;;sessionid)
    password = md5(md5(明文) + md5(randnumber.lower()))   randnumber 常态为空
    plain    = _u{rn}={username}&_p{rn}={password}&randnumber={rn}&isPasswordPolicy=true
               &txt_mm_expression=&txt_mm_length=&txt_mm_userzh=&hid_flag=1&hidlag=1&hid_dxyzm=
    token    = md5(md5(plain) + md5(ts))
    params   = base64( strEnc(plain, deskey) )     ← base64 外层，内层是十六进制串
    """
    rn = ""
    username = _b64(user + ";;" + sid)
    password = _md5(_md5(pwd) + _md5(rn.lower()))
    plain = (
        "_u{r}={u}&_p{r}={p}&randnumber={r}"
        "&isPasswordPolicy=true"
        "&txt_mm_expression=&txt_mm_length=&txt_mm_userzh="
        "&hid_flag=1&hidlag=1&hid_dxyzm="
    ).format(r=rn, u=username, p=password)
    token = _md5(_md5(plain) + _md5(ts))
    if _des is None:
        raise RuntimeError("DES 模块缺失，无法登录")
    enc = _b64(_des.str_enc(plain, deskey))
    from urllib.parse import quote
    return (
        "params=" + quote(enc, safe="")
        + "&token=" + token
        + "&timestamp=" + quote(ts, safe="")
        + "&deskey=" + quote(deskey, safe="")
        + "&ssessionid=" + quote(sid, safe="")
    )


# ── 登录 ─────────────────────────────────────────────────────────────────
def login(account: str, password: str, base_url: str = "") -> str:
    """登录并返回学生信息 JSON。失败抛 RuntimeError。"""
    if base_url:
        configure(_COOKIE_DIR, base_url)
    if not account or not password:
        raise ValueError("账号和密码不能为空")

    s = _new_session()
    _try(lambda: s.get(BASE + "/cas/login.action", timeout=20))
    page = _try(lambda: s.get(BASE + "/cas/login.action", timeout=20)).text
    m = re.search(r'_sessionid\s*=\s*"([0-9A-Fa-f]{32})"', page)
    if not m:
        raise RuntimeError(
            "登录页未找到 _sessionid（请求 %s/cas/login.action，返回 %d 字节）"
            % (BASE, len(page))
        )
    sid = m.group(1)

    deskey = _try(
        lambda: s.get(BASE + "/frame/homepage?method=getTempDeskey", timeout=20)
    ).text.strip()
    ts = _try(
        lambda: s.get(BASE + "/frame/homepage?method=getTempNowtime", timeout=20)
    ).text.strip()

    body = _build_body(account, password, deskey, ts, sid)
    r = s.post(BASE + "/cas/logon.action", data=body, timeout=25, headers={
        "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
        "X-Requested-With": "XMLHttpRequest",
        "Referer": BASE + "/cas/login.action",
    })
    try:
        j = r.json()
    except Exception:
        raise RuntimeError("登录响应非 JSON：" + r.text[:200])
    if j.get("status") != "200":
        raise RuntimeError(str(j.get("message") or j))

    # 关键：必须走一遍门户，否则教务上下文仍是 guest
    result = j.get("result") or ""
    s.get(ROOT + result, timeout=20)

    # 校验身份确实生效
    info = _read_user_info(s)
    if not info.get("loginid") or info["loginid"] in ("kingo.guest", "游客"):
        raise RuntimeError("会话未激活（仍是 guest），请检查账号密码")

    _SESSION[account] = s
    _save_cookies(s)
    info.update({"ok": True, "sessionid": sid, "termFirstMonday": TERM_FIRST_MONDAY})
    return json.dumps(info, ensure_ascii=False)


def _read_user_info(sess) -> dict:
    """从 SetMainInfo.jsp 读当前登录身份。"""
    out = {"loginid": "", "usertype": "", "schoolCode": "", "userName": ""}
    try:
        t = sess.get(BASE + "/frame/home/js/SetMainInfo.jsp", timeout=20).text
        for key, pat in (
            ("loginid", r"_loginid\s*=\s*'([^']*)'"),
            ("usertype", r"_usertype\s*=\s*'([^']*)'"),
            ("schoolCode", r"_schoolCode\s*=\s*'([^']*)'"),
            ("userName", r"_userName\s*=\s*'([^']*)'"),
        ):
            m = re.search(pat, t)
            if m:
                out[key] = m.group(1)
        m = re.search(r"_xnxqDesc\s*=\s*'([^']*)'", t)
        if m:
            out["termDesc"] = m.group(1)
    except Exception:
        pass
    return out


def session_alive(base_url: str = "") -> bool:
    """本地会话是否还能用（不重新登录）。"""
    if base_url:
        configure(_COOKIE_DIR, base_url)
    if _SESSION:
        return True
    if not _cookie_path() or not os.path.exists(_cookie_path()):
        return False
    s = _new_session()
    if not _load_cookies(s):
        return False
    info = _read_user_info(s)
    return bool(info.get("loginid")) and info["loginid"] not in ("kingo.guest", "游客")


def _session(account: str, password: str):
    """复用进程内会话；失效则重登。"""
    s = _SESSION.get(account)
    if s is not None:
        info = _read_user_info(s)
        if info.get("loginid") and info["loginid"] not in ("kingo.guest", "游客"):
            return s
    login(account, password)
    return _SESSION[account]


# ── 课表抓取 ─────────────────────────────────────────────────────────────
def fetch_raw(sess, xnxq: str = "2026,0", weeks: str = "") -> bytes:
    r = sess.post(BASE + "/frame/desk/showLessonScheduleDetail.action",
                  data={"weeks": weeks, "xnxq": xnxq}, timeout=30)
    return r.content


COURSE_RE = re.compile(
    r"^(?P<name>.+?)\s+(?P<teacher>[^\s(]+)\s*\((?P<weeks>[^)]*?)\s+(?P<room>[^)]*)\)\s*$"
)


def _cells(raw: bytes):
    html = raw.decode("utf-8", "replace")
    rows = re.findall(r"<tr[^>]*>(.*?)</tr>", html, re.S)
    grid = []
    for row in rows:
        tds = re.findall(r"<td[^>]*>(.*?)</td>", row, re.S)
        cs = []
        for td in tds:
            t = re.sub(r"<br\s*/?>", "\n", td, flags=re.I)
            t = re.sub(r"<[^>]+>", "\n", t)
            t = t.replace("&ensp;", "").replace("&nbsp;", " ")
            t = re.sub(r"[ \t]+", " ", t)
            t = re.sub(r"\n\s*\n+", "\n", t).strip()
            cs.append(t)
        grid.append(cs)
    return grid


def expand_weeks(expr: str):
    ws = set()
    for part in re.split(r"[,，\s]+", expr or ""):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            try:
                a, b = part.split("-", 1)
                ws.update(range(int(a), int(b) + 1))
            except ValueError:
                pass
        elif part.isdigit():
            ws.add(int(part))
    return sorted(ws)


def parse(raw: bytes) -> dict:
    grid = _cells(raw)
    if not grid:
        return {"term": "", "courses": []}

    term = ""
    for row in grid:
        if len(row) == 1 and ("学年" in row[0] or "学期" in row[0]):
            term = row[0].strip()

    courses = []
    for row in grid:
        if not any(row):
            continue
        # 定位节次列：第一个纯数字单元格（兼容 8 列/9 列混排）
        per_i = None
        for i, c in enumerate(row):
            if re.fullmatch(r"\d{1,2}", c.strip()):
                per_i = i
                break
        if per_i is None:
            continue
        period = int(row[per_i].strip())
        for idx in range(per_i + 1, len(row)):
            wd = idx - per_i          # 1..7
            if wd < 1 or wd > 7:
                continue
            cell = row[idx]
            if not cell:
                continue
            for line in cell.split("\n"):
                line = line.strip()
                if not line:
                    continue
                m = COURSE_RE.match(line)
                if m:
                    courses.append({
                        "name": m.group("name").strip(),
                        "teacher": m.group("teacher").strip(),
                        "weeksRaw": m.group("weeks").strip(),
                        "room": m.group("room").strip(),
                        "weekday": wd,
                        "period": period,
                    })
                else:
                    courses.append({
                        "name": line, "teacher": "", "weeksRaw": "",
                        "room": "", "weekday": wd, "period": period,
                    })

    courses = _dedup(courses)
    _mark_adjust(courses)
    return {"term": term, "courses": courses}


def _dedup(courses):
    seen = set()
    out = []
    for c in courses:
        k = (c["name"], c["teacher"], c["weeksRaw"], c["room"], c["weekday"], c["period"])
        if k in seen:
            continue
        seen.add(k)
        out.append(c)
    return out


def _mark_adjust(courses):
    """标注调课。skzs 为单周值 → 一次性调课/补课。"""
    for c in courses:
        expr = (c.get("weeksRaw") or "").strip()
        ws = expand_weeks(expr)
        one_off = bool(ws) and len(ws) == 1 and "-" not in expr and "," not in expr
        c["weeks"] = ws
        c["isOneOff"] = one_off
        c["isAdjusted"] = one_off
    return courses


def stable_key(c: dict) -> str:
    """与 Kotlin 侧 CourseBlock.stableKey 完全一致：name|day|start|end|teacher|className"""
    return "|".join(str(x) for x in (
        c["name"], c["day"], c["startSection"], c["endSection"],
        c["teacher"], c.get("className", ""),
    ))


def _to_client(payload: dict) -> dict:
    """转成 SDK 归一化格式（与 urp_bridge 的 fetch_schedule 输出一致）。

    字段契约（Kotlin 侧 parseBridgeJson 按此解析）：
      course      课程名        week_day   星期 1-7
      place       地点          section    节次字符串，如 "1-2"
      teacher     教师          weeks_arr  周次数组
      campus      校区          weeks_text 周次文本
    """
    out = []
    for c in payload["courses"]:
        sec = c["period"]
        st, et = SECTION_TIME.get(sec, ("", ""))
        out.append({
            "course": c["name"],
            "place": c["room"],
            "teacher": c["teacher"],
            "campus": "本部校区",
            "week_day": c["weekday"],
            "section": str(sec),
            "weeks_arr": c["weeks"],
            "weeks_text": (c["weeksRaw"] + "周") if c["weeksRaw"] else "",
            "class_name": "",
            # 扩展字段：Kotlin 侧可选读，用于标记调课
            "is_one_off": c["isOneOff"],
            "start_time": st,
            "end_time": et,
        })
    return {"courses": out}


def fetch_schedule(account: str, password: str, week: int = 0,
                   cookie_dir: str = "") -> str:
    """拉取课表。week=0 表示全学期，>0 只取该周。

    返回归一化 JSON：{term, termFirstMonday, week, courses:[...], fetchedAt}
    """
    if cookie_dir:
        configure(cookie_dir)
    sess = _session(account, password)
    weeks = "" if not week else str(week)
    raw = fetch_raw(sess, "2026,0", weeks)
    payload = parse(raw)
    data = _to_client(payload)
    data["username"] = ""
    try:
        info = _read_user_info(sess)
        data["username"] = info.get("userName") or ""
    except Exception:
        pass
    data["term"] = payload.get("term", "")
    data["term_start"] = TERM_FIRST_MONDAY
    data["week"] = week
    data["fetchedAt"] = int(time.time())
    data["backend"] = "wzzy"
    data["account"] = account
    # 教务侧的真实作息：好友课表要按她学校的节次时间画，不能用我这边的设置
    data["sections"] = [
        {"period": p, "start": st, "end": et}
        for p, (st, et) in sorted(SECTION_TIME.items())
    ]
    return json.dumps(data, ensure_ascii=False)


# ── 调课推断：两次快照比对 ───────────────────────────────────────────────
def _start_of(c):
    """从 section 字符串取起始节。"""
    return int(str(c["section"]).split("-")[0]) if c.get("section") else 0


def _slot(c):
    """时间槽：星期 + 起始节 + 地点 + 周次。

    必须带周次：同一门课在不同周可能出现在不同位置（一次调课会同时产生
    「第13周周四」与「第14周周二」两条），不带周次就无法区分调课与新增。
    """
    return (c["week_day"], _start_of(c), c.get("place", ""),
            tuple(c.get("weeks_arr") or []))


def _course_name(c):
    return (c["course"], c.get("teacher", ""))


def diff_schedules(old_json: str, new_json: str) -> str:
    """对比两次课表快照，推断调课。

    以「课程名+教师」为单位比较时间槽集合：
      时间槽减少 → 原位置被调走/取消
      时间槽增加 → 新位置调入/补课
      同时有减有增 → 判为调课，按位置顺序配对

    注意：只能比对「同一份全学期课表、不同时间点」的两次快照。
    拿第 13 周和第 14 周相比会误判（不同周课本来就不同）。
    """
    try:
        old = json.loads(old_json or "{}")
        new = json.loads(new_json or "{}")
    except Exception:
        return json.dumps({"removed": [], "added": [], "moved": [],
                           "summary": "解析失败"}, ensure_ascii=False)

    def group(courses):
        g = {}
        for c in courses:
            g.setdefault(_course_name(c), {})[_slot(c)] = c
        return g

    og = group(old.get("courses") or [])
    ng = group(new.get("courses") or [])

    moved, removed_all, added_all = [], [], []

    for name in set(og) | set(ng):
        o, n = og.get(name, {}), ng.get(name, {})
        gone = sorted([v for k, v in o.items() if k not in n],
                      key=lambda x: (x["week_day"], _start_of(x)))
        came = sorted([v for k, v in n.items() if k not in o],
                      key=lambda x: (x["week_day"], _start_of(x)))
        if not gone and not came:
            continue

        # 按位置顺序一一配对（连堂课整体后移时语义正确）
        pairs = min(len(gone), len(came))
        for i in range(pairs):
            r, a = gone[i], came[i]
            moved.append({
                "course": r["course"],
                "teacher": r.get("teacher", ""),
                "from": {"week_day": r["week_day"], "section": _start_of(r),
                         "time": r.get("start_time", ""), "place": r.get("place", "")},
                "to": {"week_day": a["week_day"], "section": _start_of(a),
                       "time": a.get("start_time", ""), "place": a.get("place", "")},
                "text": _describe_move(r, a),
            })
        removed_all += gone[pairs:]
        added_all += came[pairs:]

    def brief(v):
        return {"course": v["course"], "teacher": v.get("teacher", ""),
                "place": v.get("place", ""), "week_day": v["week_day"],
                "section": _start_of(v), "start_time": v.get("start_time", "")}

    return json.dumps({
        "removed": [brief(v) for v in removed_all],
        "added": [brief(v) for v in added_all],
        "moved": moved,
        "summary": _summary(removed_all, added_all, moved),
    }, ensure_ascii=False)


_WD = "一二三四五六日"


def _describe_move(old, new) -> str:
    return (
        "{n}（{t}）由 周{d1} 第{s1}节 {r1} 调到 周{d2} 第{s2}节 {r2}".format(
            n=old["course"], t=old.get("teacher") or "未知教师",
            d1=_WD[old["week_day"] - 1], s1=_start_of(old),
            r1=old.get("place") or "未填",
            d2=_WD[new["week_day"] - 1], s2=_start_of(new),
            r2=new.get("place") or "未填",
        )
    )


def _summary(removed, added, moved) -> str:
    if not removed and not added and not moved:
        return "课表无变化"
    parts = []
    if moved:
        parts.append("%d 节课被调课" % len(moved))
    if removed:
        parts.append("%d 节课取消" % len(removed))
    if added:
        parts.append("%d 节课新增" % len(added))
    return "，".join(parts)


# ── 转成 Tgu 的 CourseChange（异动通知）────────────────────────────────
def to_course_changes(diff_json: str, detected_at: int = 0) -> str:
    """把 diff_schedules 的结果转成 Tgu 的 CourseChange 列表。

    ChangeType: added / changed / removed
    字段：type, course, detail, detectedAt
    """
    try:
        d = json.loads(diff_json or "{}")
    except Exception:
        return "[]"
    ts = detected_at or int(time.time())
    out = []
    for m in d.get("moved") or []:
        out.append({
            "type": "changed",
            "course": m["course"],
            "detail": m["text"],
            "detectedAt": ts,
        })
    for r in d.get("removed") or []:
        out.append({
            "type": "removed",
            "course": r["course"],
            "detail": "取消了 周{d} 第{s}节 {p}".format(
                d=_WD[r["week_day"] - 1], s=r["_start"], p=r["place"] or "未填"),
            "detectedAt": ts,
        })
    for a in d.get("added") or []:
        out.append({
            "type": "added",
            "course": a["course"],
            "detail": "新增 周{d} 第{s}节 {p}".format(
                d=_WD[a["week_day"] - 1], s=a["_start"], p=a["place"] or "未填"),
            "detectedAt": ts,
        })
    return json.dumps(out, ensure_ascii=False)


def refresh_and_diff(account: str, password: str, old_json: str,
                     cookie_dir: str = "") -> str:
    """一次完整刷新：抓新课表 → 与旧快照比对 → 返回 {schedule, changes, summary}。

    给「打开 App 刷新课表 + 有调课就提醒」用，一次调用拿全部结果。
    """
    new_json = fetch_schedule(account, password, 0, cookie_dir)
    diff_json = diff_schedules(old_json, new_json)
    try:
        diff = json.loads(diff_json)
    except Exception:
        diff = {}
    return json.dumps({
        "schedule": json.loads(new_json),
        "changes": json.loads(to_course_changes(diff_json)),
        "summary": diff.get("summary", ""),
        "hasChange": bool(diff.get("moved") or diff.get("removed") or diff.get("added")),
    }, ensure_ascii=False)


# ── 成绩查询 ─────────────────────────────────────────────────────────────
# 成绩页是「报表」：/student/xscj.stuckcj.jsp 只是壳，
# 点「检索」时表单 POST 到 /student/xscj.stuckcj_data.jsp，结果进 iframe。
# 表头列名按学校配置会变，所以这里不做字段映射，原样把二维表交出去，
# 由 Kotlin 侧按列名找（见 WzzyRepository.scoreColumns）。
SCORE_URL = "/student/xscj.stuckcj_data.jsp"
SCORE_PAGE = "/student/xscj.stuckcj.jsp?menucode=S40303"


def _table_rows(html: str):
    """把报表 HTML 拆成二维数组。第一行通常是表头。"""
    import html as _html

    rows = []
    for tr in re.findall(r"<tr[^>]*>(.*?)</tr>", html, re.S | re.I):
        cells = []
        for td in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", tr, re.S | re.I):
            txt = re.sub(r"<br\s*/?>", " ", td, flags=re.I)
            txt = re.sub(r"<[^>]+>", "", txt)
            txt = _html.unescape(txt)
            txt = re.sub(r"[ \t\u00a0]+", " ", txt).strip()
            cells.append(txt)
        if cells:
            rows.append(cells)
    return rows


def fetch_scores(account: str, password: str, xn: str = "", xq: str = "",
                 mode: str = "sjxz1", base_url: str = "") -> str:
    """查成绩。

    mode: sjxz1=入学以来  sjxz2=按学年  sjxz3=按学期
    xn/xq 仅在 sjxz2/sjxz3 时有效（xq: 0=第一学期 1=第二学期）
    返回 {"ok":bool, "headers":[...], "rows":[[...]], "message":str}
    """
    # ★ 每次调用自己拨一次 BASE。
    #   BASE 是模块级全局，App 启动 / 设置变化时都会被别处 configure 一遍；
    #   若只靠 Kotlin 调用前 configure，中间任何一次 settings 发射都能把它拨回去，
    #   典型症状就是「梧州成绩打到天津地址上，报登录页未找到 _sessionid」。
    if base_url:
        configure(_COOKIE_DIR, base_url)

    try:
        sess = _session(account, password)
    except Exception as e:
        return json.dumps({"ok": False, "message": _err_msg(e)}, ensure_ascii=False)

    try:
        sess.get(BASE + SCORE_PAGE, timeout=25)
    except Exception:
        pass

    data = {
        "sjxz": mode, "ysyx": "", "yxcj": "", "zx": "1", "fx": "1", "wz": "0",
        "rxnj": xn or time.strftime("%Y"), "nj": xn or time.strftime("%Y"),
        "xn": xn, "xn1": str(int(xn) + 1) if xn else "", "xq": xq,
        "ysyxS": "on", "sjxzS": "on", "zxC": "on", "fxC": "on",
        "xsjd": "1", "menucode_current": "S40303",
    }
    try:
        r = sess.post(BASE + SCORE_URL, data=data,
                      headers={"Referer": BASE + SCORE_PAGE}, timeout=30)
    except Exception as e:
        return json.dumps({"ok": False, "message": "请求失败：%s" % e}, ensure_ascii=False)

    rows = _table_rows(r.text)
    if not rows:
        return json.dumps({"ok": True, "headers": [], "rows": [],
                           "message": "这段时间没有成绩"}, ensure_ascii=False)
    return json.dumps({"ok": True, "headers": rows[0], "rows": rows[1:],
                       "message": ""}, ensure_ascii=False)


# ── 考试安排 ─────────────────────────────────────────────────────────────
# /student/ksap.ksapb.html 是壳；真正数据要：
#   ① 先 POST STU_DynamicInitDataAction.do?classPath=examArrangeInfo 初始化
#   ② 再 POST ksap.ksapb_date.jsp，参数 xnxq（"学年,学期"）和 kslc（考试场次）
# 少了①会直接返回空响应体。
EXAM_PAGE = "/student/ksap.ksapb.html"
EXAM_URL = "/student/ksap.ksapb_date.jsp"
EXAM_INIT = "/STU_DynamicInitDataAction.do?classPath=examArrangeInfo"


def fetch_exams(account: str, password: str, xnxq: str = "", kslc: str = "1",
                base_url: str = "") -> str:
    """查考试安排。xnxq 形如 "2026,0"（学年,学期），留空按当前学年。"""
    if base_url:
        configure(_COOKIE_DIR, base_url)
    try:
        sess = _session(account, password)
    except Exception as e:
        return json.dumps({"ok": False, "message": _err_msg(e)}, ensure_ascii=False)

    if not xnxq:
        xnxq = "%s,0" % time.strftime("%Y")
    xn, _, xq = xnxq.partition(",")

    try:
        sess.get(BASE + EXAM_PAGE, timeout=25)
        sess.post(BASE + EXAM_INIT, data={},
                  headers={"Referer": BASE + EXAM_PAGE}, timeout=20)
        r = sess.post(
            BASE + EXAM_URL,
            data={"xn": xn, "xq": xq or "0", "title": "考试安排表",
                  "xnxq": xnxq, "kslc": kslc},
            headers={"Referer": BASE + EXAM_PAGE},
            timeout=30,
        )
    except Exception as e:
        return json.dumps({"ok": False, "message": "请求失败：%s" % e}, ensure_ascii=False)

    rows = _table_rows(r.text)
    if not rows:
        tip = "这段时间没有考试安排"
        m = re.search(r"([^\s<>]*(?:没有检索到记录|暂无|没有)[^\s<>]*)", r.text)
        if m:
            tip = m.group(1)
        return json.dumps({"ok": True, "headers": [], "rows": [],
                           "message": tip}, ensure_ascii=False)
    return json.dumps({"ok": True, "headers": rows[0], "rows": rows[1:],
                       "message": ""}, ensure_ascii=False)


# ── 调课通知 ─────────────────────────────────────────────────────────────
# /student/jxap.jxaptzxx.html 是壳；POST jxap.jxaptzxx_rpt.jsp 出报表，
# 一次返回整学期所有通知（实测 62 条），每条是一张「调课通知」表。
CHANGE_PAGE = "/student/jxap.jxaptzxx.html"
CHANGE_URL = "/student/jxap.jxaptzxx_rpt.jsp"

_KIND_WORDS = ("补课", "调课", "停课", "调停", "代课")

# 这些是「下一行标签」，取到它们说明本格本来是空的
_LABELS = {
    "周次", "节次", "地点", "教师", "授课方式", "调课项目", "调课前", "调课后",
    "上课班级构成：", "调课原因：", "备注：", "上课班号：",
}


def _val(cells, label, offset=1):
    v = _after(cells, label, offset)
    return "" if v in _LABELS else v


def _cells_of(chunk: str):
    """把一段 HTML 表格拆成按顺序的单元格文本。"""
    import html as _html

    out = []
    for td in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", chunk, re.S | re.I):
        t = re.sub(r"<br\s*/?>", " ", td, flags=re.I)
        t = re.sub(r"<[^>]+>", "", t)
        t = _html.unescape(t)
        # 青果的「课　　程：」用的是 U+2002 这类排版空格，不清掉会导致标签匹配不上
        t = re.sub(r"[\s\u00a0\u2000-\u200a\u202f\u3000]+", "", t)
        if t:
            out.append(t)
    return out


def _after(cells, label, offset=1):
    """取某个标签的值。

    两种排法都要认：
      · 值与标签同格（「课程：工程制图」）→ 返回冒号后那截
      · 值在下一格（表格是「周次 | 14 | 空」这种）→ 返回后面第 offset 格
    """
    for i, c in enumerate(cells):
        if not c.startswith(label):
            continue
        rest = c[len(label):].lstrip("：:")
        if rest:
            return rest
        j = i + offset
        if j < len(cells):
            return cells[j]
        return ""
    return ""


def parse_lesson_changes(html: str):
    import html as _html

    chunks = html.split("梧州职业学院调课通知")
    items = []
    for ch in chunks[1:]:
        cells = _cells_of(ch)
        if not cells:
            continue
        # 类型：调课时间之后那个短词
        kind = ""
        for c in cells[:12]:
            if c in _KIND_WORDS:
                kind = c
                break
        course = _after(cells, "课程：")
        course = re.sub(r"^\[[^\]]*\]", "", course)
        no = _after(cells, "上课班号：")
        week_before = _val(cells, "周次", 1)
        week_after = _val(cells, "周次", 2)
        period_before = _val(cells, "节次", 1)
        period_after = _val(cells, "节次", 2)
        room_before = _val(cells, "地点", 1)
        room_after = _val(cells, "地点", 2)
        teacher = re.sub(r"^\[[^\]]*\]", "", _after(cells, "教师", 1))
        classes = _after(cells, "上课班级构成：")
        reason = _after(cells, "调课原因：").split("备注")[0].strip("：:")
        # 日期在「调课时间：2026-11-3014:53」里，去空格后连在一起了
        notice_at = ""
        for c in cells:
            m = re.search(r"\d{4}-\d{2}-\d{2}", c)
            if m:
                hm = re.search(r"(\d{2}):(\d{2})", c)
                notice_at = m.group(0) + (" " + hm.group(1) + ":" + hm.group(2) if hm else "")
                break
        if not course:
            continue
        items.append({
            "kind": kind or "调课",
            "course": course,
            "classNo": no,
            "weekBefore": week_before,
            "weekAfter": week_after,
            "periodBefore": period_before,
            "periodAfter": period_after,
            "roomBefore": room_before,
            "roomAfter": room_after,
            "teacher": teacher,
            "classes": classes,
            "reason": reason,
            "noticeAt": notice_at,
        })
    return items


def fetch_lesson_changes(account: str, password: str, xn: str = "", xq: str = "0") -> str:
    """拉整学期调课通知，返回 {"ok":bool,"items":[...],"message":str}。"""
    try:
        sess = _session(account, password)
    except Exception as e:
        return json.dumps({"ok": False, "items": [], "message": _err_msg(e)}, ensure_ascii=False)

    if not xn:
        xn = time.strftime("%Y")
    try:
        sess.get(BASE + CHANGE_PAGE, timeout=25)
        r = sess.post(
            BASE + CHANGE_URL,
            data={"xh": account, "xn": xn, "xq": xq, "xn1": str(int(xn) + 1), "_xq": xq},
            headers={"Referer": BASE + CHANGE_PAGE},
            timeout=40,
        )
    except Exception as e:
        return json.dumps({"ok": False, "items": [], "message": "请求失败：%s" % e}, ensure_ascii=False)

    items = parse_lesson_changes(r.text)
    return json.dumps({"ok": True, "items": items, "message": ""}, ensure_ascii=False)
