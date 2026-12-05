# -*- coding: utf-8 -*-
"""把几个 dict 返回的函数包成 JSON 字符串版本。

── 为什么需要这个薄壳 ────────────────────────────────────────────

Chaquopy 的 `callAttr` 返回 PyObject。把它转成 Java Map 时：
  · `toJava(HashMap::class.java)` 得到的是 `Map<PyObject, PyObject>`
  · 键仍是 PyObject，Kotlin 侧 `r["ok"]` 取不到值
  · 嵌套的 list / dict 更是无法直接使用

项目里早就有一条走通的路径（见 urp_bridge.session_state 一类）：
    Python 返回 json.dumps(...) 字符串 → Kotlin toJava(String) → JSONObject

本模块就干这一件事：把 ocr_status / server_config / probe_server /
login_auto 的结果统一转成 JSON 字符串。Kotlin 侧只调 `*_json` 版本，
不再碰 PyObject 到 Map 的转换，彻底绕开上面那些坑。
"""
import json


def dump(obj) -> str:
    """安全序列化：遇到不可序列化的值直接转成字符串，不抛异常。"""
    try:
        return json.dumps(obj, ensure_ascii=False, default=str)
    except Exception as exc:
        return json.dumps({"error": "序列化失败：%s" % exc}, ensure_ascii=False)
