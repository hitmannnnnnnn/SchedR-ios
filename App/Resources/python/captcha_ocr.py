# -*- coding: utf-8 -*-
"""远程验证码 OCR 客户端。

── 设计前提（2026-11-26 实测得出，别再走弯路）────────────────────────

1. **session 必须留在手机，服务端只做识别。**
   实测过「服务端取图 + 服务端登录」这条路，走不通：
   /captcha 返回的 cookies 里 `student.urpSoft.cn` 才是真 JSESSIONID
   （同名字段 JSESSIONID 是假线索），注入后能拿到登录页，
   但服务端 /login 成功后**不返回任何 cookie**，登录态锁死在它进程里，
   手机拿不到，也就取不了成绩。

   所以正确分工是：
       手机：GET /img/captcha.jpg 建 session、GET /login 拿 token、POST 提交
       服务端：收一张 base64 图，回 {"guess": "xxxx"}

2. **必须用手机自己的 session 提交。**
   让手机去 GET /login 会刷新验证码绑定，
   服务端刚认出来的结果立刻作废（实测 badCaptcha）。

3. 服务端没提供 /ocr 接口时，这里返回 None，
   上层自动回落到「用户手输」，现有流程完全不受影响。

── 服务端需要的接口 ──────────────────────────────────────────────────

    POST /ocr
    Header: X-Token: <token>
    Body  : {"image": "<base64 jpg，不带 data:image/... 前缀>"}
    返回  : {"guess": "a1b2", "confidence": 0.93}

识别率参考（服务端 /stats 实测）：
    ok4_rate 75.9%   手动标注真实准确率 56.4%
手机本地 ddddocr 实测 87.5%，更高但需要 90MB 的 onnxruntime。
"""
import base64
import json
import time
import urllib.error
import urllib.request

# 默认配置；App 侧可通过 configure() 覆盖
_DEFAULT_BASE = "http://de2.nodaroo.fun:26020"
_DEFAULT_TOKEN = "Hd0ZiypKXQ6RWyT26Ahi5PKlkIB21m9"
_UA = "tgu-captcha-client/1.0"

_CFG = {
    "base": _DEFAULT_BASE,
    "token": _DEFAULT_TOKEN,
    "enabled": True,     # 关掉就完全走手输
    "timeout": 25,       # 单次请求超时（秒）
    "min_conf": 0.0,     # 低于此置信度视为识别失败，回落手输
    "last_error": "",
}


def configure(base=None, token=None, enabled=None, timeout=None, min_conf=None):
    """覆盖远程 OCR 配置。传 None 表示该项不变。"""
    if base is not None:
        _CFG["base"] = str(base).rstrip("/")
    if token is not None:
        _CFG["token"] = str(token)
    if enabled is not None:
        _CFG["enabled"] = bool(enabled)
    if timeout is not None:
        _CFG["timeout"] = int(timeout)
    if min_conf is not None:
        _CFG["min_conf"] = float(min_conf)
    return dict(_CFG)


def config():
    return {k: v for k, v in _CFG.items()}


def last_error() -> str:
    """上一次识别失败的原因，供界面展示。空字符串表示没出错。"""
    return _CFG.get("last_error", "")


def _post(path, body, timeout, tries=3):
    """带重试的 JSON POST。返回 dict；失败抛异常。"""
    url = _CFG["base"] + path
    payload = json.dumps(body).encode("utf-8")
    headers = {
        "Content-Type": "application/json",
        "X-Token": _CFG["token"],
        "User-Agent": _UA,
    }
    last = None
    for i in range(tries):
        try:
            req = urllib.request.Request(url, data=payload, headers=headers)
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return json.loads(resp.read().decode("utf-8", "replace"))
        except urllib.error.HTTPError as e:
            # 401 是 Token 错了，重试没有意义
            if e.code == 401:
                raise RuntimeError("OCR 服务 Token 无效")
            last = e
        except Exception as e:          # 网络抖动 / 超时
            last = e
        if i < tries - 1:
            time.sleep(1.2 * (i + 1))
    raise RuntimeError("OCR 服务不可用：%s" % type(last).__name__)


def recognize(image_bytes) -> dict:
    """识别一张验证码图片。

    返回 {"ok": bool, "guess": str, "confidence": float, "reason": str}
    ok=False 时 guess 为空，上层应当回落到手输。

    这个函数**从不抛异常**——OCR 失败不该让整个登录流程崩掉，
    最坏情况就是退回到用户手输。
    """
    if not image_bytes:
        return {"ok": False, "guess": "", "confidence": 0.0, "reason": "空图片"}
    if not _CFG["enabled"]:
        return {"ok": False, "guess": "", "confidence": 0.0, "reason": "远程识别已关闭"}

    try:
        b64 = base64.b64encode(image_bytes).decode("ascii")
        t0 = time.time()
        r = _post("/ocr", {"image": b64}, _CFG["timeout"])
        ms = int((time.time() - t0) * 1000)
    except Exception as exc:
        msg = str(exc)
        _CFG["last_error"] = msg
        return {"ok": False, "guess": "", "confidence": 0.0, "reason": msg}

    guess = str(r.get("guess") or "").strip()
    conf = float(r.get("confidence") or 0.0)
    _CFG["last_error"] = ""

    # 服务端可能返回 error 字段（比如认不出来）
    if not guess:
        return {"ok": False, "guess": "", "confidence": conf,
                "reason": str(r.get("error") or "服务端没有返回识别结果")}

    if conf < _CFG["min_conf"]:
        return {"ok": False, "guess": guess, "confidence": conf,
                "reason": "置信度 %.2f 低于阈值 %.2f" % (conf, _CFG["min_conf"])}

    return {"ok": True, "guess": guess, "confidence": conf, "reason": "", "ms": ms}


def available() -> bool:
    """探测 /ocr 接口是否已经就绪。

    服务端还没加这个接口时会 404，这里返回 False，上层直接走手输，
    不必每次都白等一次超时。
    """
    if not _CFG["enabled"]:
        return False
    try:
        # 传一个极小的假图，只看接口是否存在
        # 404 = 未实现；400/200 = 接口在，能接受请求
        b64 = base64.b64encode(b"\xff\xd8\xff\xd9").decode("ascii")
        req = urllib.request.Request(
            _CFG["base"] + "/ocr",
            data=json.dumps({"image": b64}).encode("utf-8"),
            headers={
                "Content-Type": "application/json",
                "X-Token": _CFG["token"],
                "User-Agent": _UA,
            },
        )
        with urllib.request.urlopen(req, timeout=8) as resp:
            return resp.status != 404
    except urllib.error.HTTPError as e:
        return e.code != 404
    except Exception:
        return False
