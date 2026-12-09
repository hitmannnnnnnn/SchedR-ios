"""教务桥接结果的安全 JSON 序列化工具。"""
import json


def dump(obj) -> str:
    """安全序列化：遇到不可序列化的值直接转成字符串，不抛异常。"""
    try:
        return json.dumps(obj, ensure_ascii=False, default=str)
    except Exception as exc:
        return json.dumps({"error": "序列化失败：%s" % exc}, ensure_ascii=False)
