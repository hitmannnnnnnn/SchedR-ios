"""离线验证：requests.py 兼容层 + schedule_bridge 路由（不联网，socket 打桩）。"""
import json
import os
import sys

sys.path.insert(0, os.path.abspath("App/Resources/python"))

import requests  # 本地 requests.py

# ---- 1. Session 基础行为 ----
s = requests.Session()
assert s.verify is True
s.headers["X-Test"] = "1"
s.verify = False
assert s.verify is False

# ---- 1.4 扩展模块探测（真机 lib-dynload 是否正确） ----
import urp_bridge
probe = urp_bridge.import_probe("json,math,hashlib,ssl")
assert isinstance(probe, str) and probe
for part in probe.split(","):
    name, _, status = part.partition("=")
    assert status == "ok", "扩展模块 %s 导入失败：%s" % (name, status)

# ---- 1.45 学生姓名提取（不能拿学号冒充姓名） ----
# 下面这些字典是**我自己构造的输入**，只用于验证提取器的逻辑；
# 不代表教务真实响应结构（真实结构拿不到样本时不做断言）。
assert urp_bridge._student_name({}, "2610920449") == ""
assert urp_bridge._student_name({"userName": "张三"}, "2610920449") == "张三"
assert urp_bridge._student_name({"username": "2610920449"}, "2610920449") == "", "学号不能当姓名"
assert urp_bridge._student_name({"xm": "2610920449"}, "2610920449") == ""
assert urp_bridge._student_name({"xsxx": {"xm": "李四"}}, "2610920449") == "李四"
assert urp_bridge._student_name({"userName": "   "}, "2610920449") == ""
assert urp_bridge._student_name({"name": "1234567"}, "2610920449") == "", "纯数字不当姓名"
assert urp_bridge._student_name(None, "2610920449") == ""

# ---- 1.5 平台信息（自检页依赖它） ----
import urp_bridge
info = urp_bridge.platform_info()
assert isinstance(info, str) and info
assert "/" in info, "格式应为 版本 / 架构 / 平台"
assert info.split(" / ")[0].count(".") >= 1, "第一段应是 Python 版本号"

# ---- 2. 响应对象 ----
r = requests.Response(200, {"Location": "/x", "Content-Type": "image/jpeg"}, b"\xff\xd8\xff")
assert r.status_code == 200
assert r.headers.get("location") == "/x"
assert r.headers["LOCATION"] == "/x"
assert "location" in r.headers
assert r.content == b"\xff\xd8\xff"
assert r.text

r2 = requests.Response(200, {}, '{"a": 1}'.encode())
assert r2.json() == {"a": 1}

r3 = requests.Response(302, {}, b"")
assert r3.status_code == 302

r4 = requests.Response(500, {}, b"")
try:
    r4.raise_for_status()
    raise AssertionError("should raise")
except RuntimeError:
    pass

# 中文页面按 UTF-8 解
r5 = requests.Response(200, {}, "课表".encode("utf-8"))
assert r5.text == "课表"

# ---- 3. _request 打桩，验证参数下传 ----
captured = {}


def fake_request(self, method, url, headers=None, data=None, timeout=20, allow_redirects=True):
    captured.update(method=method, url=url, headers=headers, data=data,
                    timeout=timeout, allow_redirects=allow_redirects)
    return requests.Response(200, {}, b"ok")


requests.Session._request = fake_request
sess = requests.Session()
sess.headers["User-Agent"] = "UA"
sess.post("http://h/p", data={"j_username": "1", "j_password": "p w"}, allow_redirects=False)
assert captured["method"] == "POST"
assert captured["allow_redirects"] is False
assert captured["data"] == {"j_username": "1", "j_password": "p w"}

sess.get("http://h/g", allow_redirects=True)
assert captured["method"] == "GET"
assert captured["allow_redirects"] is True

# ---- 4. schedule_bridge 路由 ----
import schedule_bridge
import urp_bridge

assert schedule_bridge.backend_of("jwxs.tiangong.edu.cn") == "urp"
assert schedule_bridge.detect_backend("") == "urp"

try:
    schedule_bridge.fetch_schedule("20230001", "pw", 2026, 1, False,
                                   "https://jwxs.tiangong.edu.cn", "")
    raise AssertionError("should raise")
except RuntimeError as e:
    assert str(e) == "NEED_CAPTCHA", e

try:
    schedule_bridge.fetch_schedule("", "pw", 2026, 1)
    raise AssertionError("should raise")
except ValueError:
    pass

urp_bridge.fetch_schedule = lambda *a, **k: json.dumps(
    {"courses": [{"course": "高等数学", "week_day": 1, "section": "1-2",
                  "weeks_text": "1-16", "weeks_arr": [1, 2]}],
     "term_start": "2026-09-07"}
)
out = json.loads(schedule_bridge.fetch_schedule(
    "20230001", "pw", 2026, 1, True, "https://jwxs.tiangong.edu.cn", "abcd"))
assert out["backend"] == "urp"
assert out["year"] == 2026 and out["term"] == 1
assert out["username"] == "20230001"
assert out["term_start"] == "2026-09-07"
assert out["courses"][0]["course"] == "高等数学"
assert isinstance(out["updated_at"], int)

urp_bridge.fetch_schedule = lambda *a, **k: "not json"
try:
    schedule_bridge.fetch_schedule("u", "p", 2026, 1, False, "http://x", "1234")
    raise AssertionError("should raise")
except RuntimeError as e:
    assert "解析失败" in str(e)

# ---- 5. urp_bridge 内部解析 ----
cands = urp_bridge._password_candidates("Test@123")
# 实测可登录的形式：前段 = md5(md5(pw + SALT))，后段 = md5(md5(pw))，两段不等
expect = "33b039e590ca2326bff7f518335ca4e1*8177da925c9dccb757ae4611dc3e58a4"
assert expect == cands[0], cands
assert urp_bridge._md5("Test@123") == "f925916e2754e5e03f75dd58a5733251"
assert urp_bridge._md5(urp_bridge._md5("Test@123")) == "8177da925c9dccb757ae4611dc3e58a4"

weeks, text = urp_bridge._weeks_from_text("1-16周(单)")
assert weeks == [1, 3, 5, 7, 9, 11, 13, 15], weeks
assert text == "1-16周(单)", text

weeks2, _ = urp_bridge._weeks_from_text("1-4周")
assert weeks2 == [1, 2, 3, 4]

weeks3, _ = urp_bridge._weeks_from_text("1,3,5-9周")
assert weeks3 == [1, 3, 5, 6, 7, 8, 9], weeks3

weeks4, _ = urp_bridge._weeks_from_text("2-18双周")
assert weeks4 == [2, 4, 6, 8, 10, 12, 14, 16, 18], weeks4

assert urp_bridge._bitmap_text([1, 2, 3, 4]) == "1-4周"
assert urp_bridge._bitmap_text([1, 2, 5, 6]) == "1-2,5-6周"
assert urp_bridge._bitmap_text([1, 3, 5, 7]) == "1,3,5,7周(单)"
assert urp_bridge._bitmap_text([]) == ""

# ---- 6. 空闲教室：页面表单与结果表解析 ----
# 输入是**构造**的 HTML（照 URP 表单结构手写），只验证解析逻辑；
# 真实字段名要到真机上跑 classroom_buildings 才知道。
form_html = """
<form id="searchForm" action="/student/teachingResources/freeClassroomQuery/search" method="post">
  <input type="hidden" name="weeks" value="15"/>
  <input type="hidden" name="codeCampusListNumber" value="1"/>
  <select name="teaNum" id="teaNum">
    <option value="">全部教学楼</option>
    <option value="2_11" selected>西大楼</option>
    <option value="2_12">东大楼</option>
  </select>
  <select name="jslxdm"><option value="1">普通教室</option></select>
</form>
"""
form = urp_bridge.parse_classroom_form(form_html)
assert form["action"] == "/student/teachingResources/freeClassroomQuery/search", form["action"]
assert form["inputs"]["weeks"] == "15", form["inputs"]
assert form["building_field"] == "teaNum", form["building_field"]
assert [b["name"] for b in form["buildings"]] == ["全部教学楼", "西大楼", "东大楼"]
assert form["buildings"][1]["value"] == "2_11"

# 空页面不能抛异常，也不能编造字段
empty_form = urp_bridge.parse_classroom_form("")
assert empty_form == {"action": "", "inputs": {}, "building_field": "", "buildings": []}

result_html = """
<table class="dataGrid">
  <tr><th>教室</th><th>1-2节</th><th>3-4节</th><th>5-6节</th></tr>
  <tr><td>西-204</td><td>高等数学</td><td></td><td>空闲</td></tr>
  <tr><td>西-205</td><td></td><td>大学英语</td><td></td></tr>
</table>
"""
parsed = urp_bridge.parse_free_classroom_html(result_html)
assert parsed["columns"] == ["1-2节", "3-4节", "5-6节"], parsed["columns"]
assert [r["room"] for r in parsed["rows"]] == ["西-204", "西-205"], parsed["rows"]
assert parsed["rows"][0]["cells"] == ["高等数学", "", "空闲"]
assert urp_bridge._classroom_free("") is True
assert urp_bridge._classroom_free("空闲") is True
assert urp_bridge._classroom_free("高等数学") is False

# 同族 URP 的 JSON 形态：外层数组里带 records
json_text = json.dumps([{"records": [
    {"classroomName": "西-204", "buildingName": "西大楼", "status": "0", "classInfo": ""},
    {"classroomName": "西-205", "buildingName": "西大楼", "status": "1", "classInfo": "高等数学"},
]}], ensure_ascii=False)
from_json = urp_bridge.parse_free_classroom_json(json_text)
assert [r["room"] for r in from_json["rows"]] == ["西-204", "西-205"], from_json["rows"]
assert from_json["rows"][1]["building"] == "西大楼"
# 「0」被当成空，非零保留文本 —— 不猜语义，只把值交给 UI
assert from_json["rows"][0]["cells"][0] == "", from_json["rows"][0]
assert from_json["rows"][1]["cells"][1] == "高等数学", from_json["rows"][1]

# 非 JSON / 无数据都不能抛异常
assert urp_bridge.parse_free_classroom_json("not json") == {"columns": [], "rows": []}
assert urp_bridge.parse_free_classroom_json('{"data":[]}') == {"columns": [], "rows": []}
assert urp_bridge.parse_free_classroom_html("<html></html>") == {"columns": [], "rows": []}

print("ALL PYTHON CHECKS PASSED")
