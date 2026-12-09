"""标准库实现的 requests 兼容子集（仅覆盖 urp_bridge 用到的接口）。

为什么不直接 pip install requests：
Chaquopy 的 pip 阶段需要访问 PyPI / chaquo.com，本机构建环境连不上就会整包卡死。
URP 适配层实际只需要「带 Cookie 的 GET/POST + 不校验证书 + 不自动跟随跳转」，
用 urllib + http.cookiejar 完全够用，因此这里提供一个最小同形实现，
让 urp_bridge.py 保持原样（import requests / requests.Session 都不用改）。

覆盖范围：
- requests.Session()：headers / cookies / verify
- Session.get(url, headers, timeout, allow_redirects)
- Session.post(url, data, headers, timeout, allow_redirects)
- Response：status_code / headers / content / text / json()
"""

import http.cookiejar
import json as _json
import ssl
import urllib.error
import urllib.parse
import urllib.request
import functools
import gzip
import zlib


class _CaseInsensitiveDict(dict):
    """HTTP 头不区分大小写：resp.headers.get("Location") 与 "location" 等价。"""

    def _find(self, key):
        if key in self.keys():
            return key
        low = key.lower()
        for k in self.keys():
            if k.lower() == low:
                return k
        return None

    def get(self, key, default=None):
        real = self._find(key)
        return dict.get(self, real, default) if real is not None else default

    def __getitem__(self, key):
        real = self._find(key)
        if real is None:
            raise KeyError(key)
        return dict.__getitem__(self, real)

    def __contains__(self, key):
        return self._find(key) is not None


class Response:
    def __init__(self, status_code, headers, content, url=""):
        self.status_code = status_code
        self.headers = _CaseInsensitiveDict(headers or {})
        self.content = content or b""
        self.url = url

    @functools.cached_property
    def text(self):
        # 教务系统多为 UTF-8，个别页面是 GBK；先按 UTF-8 严格解，失败再退 GBK
        for enc in ("utf-8", "gbk", "latin-1"):
            try:
                return self.content.decode(enc)
            except UnicodeDecodeError:
                continue
        return self.content.decode("utf-8", "replace")

    def json(self):
        return _json.loads(self.text)

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError("HTTP %d" % self.status_code)

    def __repr__(self):
        return "<Response [%d]>" % self.status_code


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """allow_redirects=False 时把 3xx 当普通响应返回（URP 登录靠 Location 判定）。"""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class _PathFixCookieJar(http.cookiejar.CookieJar):
    """把所有 cookie 的 path 强制设成 /。

    ★ 这是「密码正确也登不上」的真正根因。

    服务端的 Set-Cookie 长这样（没有 Path 属性）：

        JSESSIONID=ba4bac7e...; Secure; HttpOnly; Expires=22-11-2026 23:50:39

    按 RFC 6265，没有 Path 时默认取**请求 URI 的目录部分**。
    这个 cookie 是在 GET /img/captcha.jpg 时下发的，
    于是 Python 把它记成 path=/img —— 只对 /img/* 生效。

    后果：随后 POST /j_spring_security_check 时，
    Cookie 头里**不会带 JSESSIONID**，服务端把每次登录都当成全新会话，
    验证码自然永远对不上，一律回 errorCode=badCaptcha；
    极少数情况返回 200 登录页，被代码兜底成「登录失败（HTTP 200）」。

    真实浏览器不会这样，因为它支持 Path 缺省回退到 "/" 的宽松处理，
    而 http.cookiejar 严格按 RFC 取目录。所以必须在这里纠正。
    """

    def set_cookie(self, cookie):
        try:
            cookie.path = "/"
        except Exception:
            pass
        return super().set_cookie(cookie)


@functools.lru_cache(maxsize=2)
def _tls_context(unverified):
    """复用 TLS 配置，保留原来的证书校验选项，不缓存连接或登录信息。"""
    ctx = ssl.create_default_context()
    if unverified:
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
    return ctx


def _read_body(response):
    """浏览器真实响应已验证使用 gzip；正文解压失败必须报告错误。"""
    body = response.read() or b""
    headers = _CaseInsensitiveDict(response.headers or {})
    encoding = str(headers.get("Content-Encoding", "")).strip().lower()
    if encoding == "gzip":
        try:
            return gzip.decompress(body)
        except (OSError, EOFError, zlib.error) as error:
            raise RuntimeError("响应压缩数据损坏，请重新查询") from error
    if encoding not in ("", "identity"):
        raise RuntimeError("服务器返回不支持的压缩格式：%s" % encoding)
    return body


def _build_opener(follow_redirects, cookiejar, unverified):
    handlers = [urllib.request.HTTPCookieProcessor(cookiejar)]
    if not follow_redirects:
        handlers.append(_NoRedirect())
    handlers.append(urllib.request.HTTPSHandler(context=_tls_context(bool(unverified))))
    return urllib.request.build_opener(*handlers)


class Session:
    def __init__(self):
        self.headers = {}
        # 用修正版 jar：cookie 一律 path=/，避免 JSESSIONID 被锁在 /img 下
        self.cookies = _PathFixCookieJar()
        self.verify = True

    # -- 内部 --------------------------------------------------------------

    def _request(self, method, url, headers=None, data=None, timeout=20,
                 allow_redirects=True):
        merged = {"User-Agent": "Mozilla/5.0 (Linux; Android 14) SchedR/1.7.0",
                  "Accept-Encoding": "gzip"}
        merged.update(self.headers or {})
        merged.update(headers or {})

        body = None
        if data is not None:
            if isinstance(data, dict):
                body = urllib.parse.urlencode(data, doseq=True).encode("utf-8")
                merged.setdefault(
                    "Content-Type", "application/x-www-form-urlencoded; charset=UTF-8"
                )
            elif isinstance(data, str):
                body = data.encode("utf-8")
            else:
                body = data

        opener = _build_opener(bool(allow_redirects), self.cookies,
                               not self.verify)
        req = urllib.request.Request(url, data=body, headers=merged, method=method)
        try:
            with opener.open(req, timeout=timeout) as resp:
                return Response(resp.status, dict(resp.headers), _read_body(resp), resp.geturl())
        except urllib.error.HTTPError as e:
            # 4xx/5xx 以及「不跟随跳转」时的 3xx 都从这里出来
            return Response(e.code, dict(e.headers or {}), _read_body(e), url)
        except urllib.error.URLError as e:
            if isinstance(e.reason, TimeoutError):
                raise TimeoutError("响应超时") from e
            raise RuntimeError("网络请求失败：%s" % (e.reason,))

    # -- 公开接口 ----------------------------------------------------------

    def get(self, url, headers=None, timeout=20, allow_redirects=True, params=None, **kwargs):
        if params:
            query = params if isinstance(params, str) else urllib.parse.urlencode(params, doseq=True)
            parts = urllib.parse.urlsplit(url)
            combined = parts.query + "&" + query if parts.query else query
            url = urllib.parse.urlunsplit(parts._replace(query=combined))
        return self._request("GET", url, headers=headers, timeout=timeout,
                             allow_redirects=allow_redirects)

    def post(self, url, data=None, headers=None, timeout=20,
             allow_redirects=True, **kwargs):
        return self._request("POST", url, headers=headers, data=data,
                             timeout=timeout, allow_redirects=allow_redirects)

    def close(self):
        self.cookies = http.cookiejar.CookieJar()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()
        return False
