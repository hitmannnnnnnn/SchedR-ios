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


original_request = requests.Session._request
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

# ---- 7. 空闲教室：我校 today 页（节次 → 一串「教室(容量)」）----
# 结构照真机截图：表格两列「节次 | 空闲教室」，单元格里是 C419 (84),C417 (84)
today_html = """
<html><body>
<a href="/student/teachingResources/freeClassroom/today?building=2_3">第二公共教学楼</a>
<a href="/student/teachingResources/freeClassroom/today?building=2_1">机械学院楼</a>
<a href="#">更多...</a>
<table>
  <tr><th>节次</th><th>空闲教室</th></tr>
  <tr><td>第7节<br>16:00-16:45</td><td>C419 (84),C417 (84),C415 (84)</td></tr>
  <tr><td>第8节<br>16:55-17:40</td><td>D103 (250),D101 (250)</td></tr>
  <tr><td>第9节<br>18:30-19:15</td><td></td></tr>
</table>
</body></html>
"""

buildings = urp_bridge.parse_classroom_buildings(today_html)
assert [b["name"] for b in buildings] == ["第二公共教学楼", "机械学院楼"], buildings
assert buildings[0]["value"] == "2_3", buildings[0]
# 「更多...」不是教学楼，不能混进来
assert all(b["name"] != "更多..." for b in buildings), buildings

today = urp_bridge.parse_classroom_today_html(today_html)
assert [s["period"] for s in today["sections"]] == [7, 8], today["sections"]
assert today["sections"][0]["time"] == "16:00-16:45", today["sections"][0]
assert [r["room"] for r in today["sections"][0]["rooms"]] == ["C419", "C417", "C415"]
assert today["sections"][0]["rooms"][0]["capacity"] == 84
assert today["sections"][1]["rooms"][0]["room"] == "D103"
# 只有节次没有教室的行（第9节）不算数据
assert all(s["period"] != 9 for s in today["sections"]), today["sections"]

# 空页面 / 乱码都不能抛
assert urp_bridge.parse_classroom_today_html("") == {"sections": [], "current": ""}
assert urp_bridge.parse_classroom_buildings("") == []
assert urp_bridge.parse_classroom_today_html("<table><tr><td>x</td></tr></table>") == {
    "sections": [], "current": ""}

# 页面高亮的教学楼要和用户选的分开报，避免「参数被忽略却显示成选中了」
highlight_html = '<li class="active">第二公共教学楼</li><li>机械学院楼</li>'
assert urp_bridge.classroom_current_building(highlight_html) == "第二公共教学楼"
assert urp_bridge.classroom_current_building("") == ""

# 真机上教室名和容量是拆在标签里的：<span>C419</span><span>(84)</span>
# 直接对单元格原文做正则匹配不到，必须先整页去标签再切片
split_html = """
<table><tr>
  <td>第7节<br/>16:00-16:45</td>
  <td><span>C419</span><span>(84)</span>,<span>C417</span>(84),C415 (84)</td>
</tr><tr>
  <td>第8节<br/>16:55-17:40</td>
  <td>D103 (250),D101 (250)</td>
</tr></table>
"""
split = urp_bridge.parse_classroom_today_html(split_html)
assert [s["period"] for s in split["sections"]] == [7, 8], split["sections"]
assert [r["room"] for r in split["sections"][0]["rooms"]] == ["C419", "C417", "C415"]
assert split["sections"][0]["time"] == "16:00-16:45", split["sections"][0]
assert [r["capacity"] for r in split["sections"][1]["rooms"]] == [250, 250]

# 教学楼不在 <a> 里时也要能抠出来
assert [b["name"] for b in urp_bridge.parse_classroom_buildings(
    '<li>第二公共教学楼</li><li>工程训练中心</li>')] == ["第二公共教学楼", "工程训练中心"]
assert [b["name"] for b in urp_bridge.parse_classroom_buildings(
    '<script>var x = [{"jxlmc": "机械学院楼"}];</script>')] == ["机械学院楼"]

# 「外壳 + iframe」：真实表格在 iframe 里，外壳本身没有节次
shell_html = '<html><body><iframe src="/student/teachingResources/freeClassroom/todayList"></iframe></body></html>'
assert urp_bridge._classroom_iframes(shell_html) == [
    "/student/teachingResources/freeClassroom/todayList"]
assert urp_bridge._classroom_iframes('<iframe src="javascript:void(0)"></iframe>') == []
metrics = urp_bridge._classroom_metrics(shell_html)
assert metrics["section_hits"] == 0 and metrics["room_hits"] == 0, metrics
assert metrics["iframes"], metrics
assert urp_bridge._classroom_absolute("https://a.edu", "/p") == "https://a.edu/p"
assert urp_bridge._classroom_absolute("https://a.edu", "p") == "https://a.edu/p"
assert urp_bridge._classroom_absolute("https://a.edu", "https://b.edu/x") == "https://b.edu/x"


# 这一页是 JS 壳子：教室数据走 XHR（浏览器 Network 里看到的是
# /student/teachingResources/freeClassroom/queryCodeTeaBuildingList?xqh=02）
assert urp_bridge._classroom_campus('xqh: "02"') == "02"
assert urp_bridge._classroom_campus("") == "02"
assert "queryCodeTeaBuildingList" in urp_bridge._classroom_ajax_names(
    '<a href="/student/teachingResources/freeClassroom/queryCodeTeaBuildingList?xqh=02">x</a>')
# /today 和 /index 是页面本身，不是数据接口
assert urp_bridge._classroom_ajax_names("freeClassroom/today freeClassroom/index") == []

buildings_json = '[{"jzwbh":"02_11","jzwmc":"第二公共教学楼"},{"jzwbh":"02_03","jzwmc":"机械学院楼"}]'
parsed_buildings = urp_bridge.parse_classroom_buildings_json(buildings_json)
assert {b["name"] for b in parsed_buildings} == {"第二公共教学楼", "机械学院楼"}, parsed_buildings
assert {b["name"]: b["value"] for b in parsed_buildings}["第二公共教学楼"] == "02_11", parsed_buildings
assert urp_bridge.parse_classroom_buildings_json("not json") == []

sections_json = '{"data":[{"jsmc":"C419","jc":7,"rl":84},{"jsmc":"C417","jc":7,"rl":84},{"jsmc":"D103","jc":8,"rl":250}]}'
parsed_sections = urp_bridge.parse_classroom_sections_json(sections_json)
assert sorted(parsed_sections) == [7, 8], parsed_sections
assert [r["room"] for r in parsed_sections[7]["rooms"]] == ["C419", "C417"]
assert parsed_sections[8]["rooms"][0]["capacity"] == 250
assert urp_bridge.parse_classroom_sections_json("<html></html>") == {}

assert urp_bridge._classroom_split_building("01|20") == ("01", "20")
assert urp_bridge._classroom_split_building("20") == ("", "20")

# 我校真实返回：校区号在 id 里，值要拼成 "校区|楼号"
official_buildings = ('[{"id":{"campusNumber":"02","teachingBuildingNumber":"03"},'
                      '"remark":"","teachingBuildingName":"机械学院楼"},'
                      '{"id":{"campusNumber":"02","teachingBuildingNumber":"20"},'
                      '"remark":"","teachingBuildingName":"第二公共教学楼"}]')
real = urp_bridge.parse_classroom_buildings_json(official_buildings)
assert [b["name"] for b in real] == ["机械学院楼", "第二公共教学楼"], real
assert real[0]["value"] == "02|03", real[0]
assert real[0]["campus"] == "02", real[0]

# 教室号两种写法都要认：C419（字母打头）、4F411（数字打头）
today_html = (
    '<table><tr><td>第8节<br>16:55-17:40</td>'
    '<td>C419 (84),C417 (84),4F411 (71),4F410 (120)</td></tr></table>')
parsed_today = urp_bridge.parse_classroom_today_html(today_html)
assert [r["room"] for r in parsed_today["sections"][0]["rooms"]] == [
    "C419", "C417", "4F411", "4F410"], parsed_today
# 纯数字不能当教室号（容量误配）
assert not urp_bridge._classroom_room_ok("84")
assert urp_bridge._classroom_room_ok("4F411")
# 前端拼地址的写法要能认出来（真实页面点楼栋看不到新请求，只能靠脚本线索）
hints = urp_bridge._classroom_js_hints(
    '<script>var base="/student/teachingResources/freeClassroom/";'
    'function go(){ $.post(base + \'queryFreeRoom\', {jzwbh:"03"}); }'
    'var bar = $.cookie("selectionBar");</script>')
assert "queryFreeRoom" in hints["names"], hints
assert "/student/teachingResources/freeClassroom/" in hints["paths"], hints
assert "selectionBar" in hints["selection"], hints
# 用户 HAR 的真实响应片段，仅保留楼栋字段和 buildingClassroom 函数。
# 原始 HAR 含会话信息，禁止整份入库。
from pathlib import Path
from unittest.mock import patch

fixtures = Path(__file__).resolve().parents[1] / "Fixtures"
all_page = (fixtures / "classroom_today_all.html").read_text(encoding="utf-8")
building_page = (fixtures / "classroom_today_building.html").read_text(encoding="utf-8")
east_json = (fixtures / "classroom_buildings_east.json").read_text(encoding="utf-8")
parsed_all = urp_bridge.parse_classroom_today_html(all_page)
parsed_building = urp_bridge.parse_classroom_today_html(building_page)
assert len(parsed_all["sections"]) == 1
assert len(parsed_all["sections"][0]["rooms"]) == 482
assert sum(r["capacity"] is None for r in parsed_all["sections"][0]["rooms"]) == 2
assert parsed_building["sections"][0]["period"] == 10
assert parsed_building["sections"][0]["time"] == "19:25-20:10"
assert len(parsed_building["sections"][0]["rooms"]) == 47
assert parsed_building["sections"][0]["rooms"][2] == {"room": "4F411", "capacity": 71}
assert not urp_bridge.parse_classroom_today_html(
    building_page.replace('tbody += "(71)";', 'tbody += "(72)";'))["sections"]
# 合成损坏输入：容量片段丢失时不能静默少返回教室。
assert not urp_bridge.parse_classroom_today_html(
    building_page.replace('tbody += "(71)";', ''))["sections"]


class ClassroomReplay:
    """离线重放真实页面与东区列表，西区列表为明确标记的合成输入。"""

    def __init__(self, page):
        self.page = page
        self.calls = []

    def post(self, url, **kwargs):
        self.calls.append(("POST", url, kwargs["data"]))
        return requests.Response(200, {}, self.page.encode("utf-8"), url)

    def get(self, url, **kwargs):
        self.calls.append(("GET", url, kwargs["params"]))
        # 合成西区楼栋，验证两校区请求和过滤，不代表学校响应。
        west = '[{"id":{"campusNumber":"01","teachingBuildingNumber":"20"},"teachingBuildingName":"合成教学楼"}]'
        body = east_json if kwargs["params"]["xqh"] == "02" else west
        return requests.Response(200, {}, body.encode("utf-8"), url)


replay = ClassroomReplay(building_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", "02|03"))
assert result["ok"], result
assert len(result["sections"][0]["rooms"]) == 47
assert replay.calls[0] == ("POST", "https://example.edu" + urp_bridge.CLASSROOM_TODAY_PATH,
                           {"position": "02_03", "xqm": "东区"})
assert len(replay.calls) == 3
assert {b["campus"] for b in result["buildings"]} == {"01", "02"}
replay = ClassroomReplay(all_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    assert json.loads(urp_bridge.fetch_free_classroom("https://example.edu"))["ok"]
    assert not json.loads(urp_bridge.fetch_free_classroom("https://example.edu", "02|03"))["ok"]
    assert not json.loads(urp_bridge.fetch_free_classroom("https://example.edu", date="2000-01-01"))["ok"]
assert not json.loads(urp_bridge.fetch_free_classroom(building="03|03"))["ok"]
# 合成 HTTP 错误与登录重定向，验证失败不会被包装为空教室。
from unittest.mock import Mock

replay = ClassroomReplay(building_page)
replay.post = Mock(return_value=requests.Response(503, {}, b"unavailable"))
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    failed = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", "02|03"))
    assert not failed["ok"] and "503" in failed["note"]
    assert failed["diag"]["page"]["status"] == 503
replay.post = Mock(return_value=requests.Response(200, {}, b"login", "https://example.edu/login"))
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "discard_cookies"):
    try:
        urp_bridge.fetch_free_classroom("https://example.edu", "02|03")
        raise AssertionError("登录失效必须向桥接层报错")
    except RuntimeError as exc:
        assert str(exc) == "NEED_CAPTCHA"
# 新 HAR 的真实渲染片段，gzip 仅用于减少仓库体积。
import gzip

empty_page = gzip.decompress((fixtures / "classroom_today_empty.html.gz").read_bytes()).decode("utf-8")
tomorrow_page = gzip.decompress((fixtures / "classroom_tomorrow_all.html.gz").read_bytes()).decode("utf-8")
empty = urp_bridge.parse_classroom_today_html(empty_page)
assert empty["recognized"] and empty["sections"] == []
assert not urp_bridge.parse_classroom_today_html("<html></html>").get("recognized")
parsed_tomorrow = urp_bridge.parse_classroom_today_html(tomorrow_page)
assert [s["period"] for s in parsed_tomorrow["sections"]] == list(range(1, 11))
assert [len(s["rooms"]) for s in parsed_tomorrow["sections"]] == [430, 430, 418, 418, 428, 428, 441, 441, 483, 483]
assert sum(len(s["rooms"]) for s in parsed_tomorrow["sections"]) == 4400
replay = ClassroomReplay(empty_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu"))
assert result["ok"] and result["sections"] == [] and result["note"]
assert result["diag"]["parsed"]["recognized"]


class TomorrowReplay(ClassroomReplay):
    def get(self, url, **kwargs):
        if url.endswith("/freeClassroomQuery/tomrrowDate"):
            self.calls.append(("GET", url, kwargs))
            return requests.Response(200, {}, self.page.encode("utf-8"), url)
        return super().get(url, **kwargs)


tomorrow_date = (urp_bridge.CalendarDate.today() + urp_bridge.timedelta(days=1)).isoformat()
replay = TomorrowReplay(tomorrow_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", date=tomorrow_date))
assert result["ok"] and len(result["sections"]) == 10, result
assert result["endpoint"] == "page-get" and result["diag"]["parsed"]["rooms"] == 4400
assert replay.calls[0][0] == "POST"
assert replay.calls[1][0:2] == ("GET", "https://example.edu/student/teachingResources/freeClassroomQuery/tomrrowDate")
assert len(replay.calls) == 3
assert not json.loads(urp_bridge.fetch_free_classroom(
    date=(urp_bridge.CalendarDate.today() + urp_bridge.timedelta(days=3)).isoformat()))["ok"]
# 合成 URL 输入：直接验证实际 HTTP 封装，避免重放 Session 绕过参数拼接。
from urllib.parse import parse_qs, urlsplit

with patch.object(requests.Session, "_request", return_value=requests.Response(200, {}, b"[]")) as request_call:
    session = requests.Session()
    session.get("https://example.edu/list?existing=1#part", params={"xqh": "02", "multi": ["a", "b"]})
    sent_url = request_call.call_args.args[1]
    assert parse_qs(urlsplit(sent_url).query) == {"existing": ["1"], "xqh": ["02"], "multi": ["a", "b"]}
    assert urlsplit(sent_url).fragment == "part"
    urp_bridge._classroom_json_get("https://example.edu", session, "queryCodeTeaBuildingList", {"xqh": "01"})
    assert parse_qs(urlsplit(request_call.call_args.args[1]).query) == {"xqh": ["01"]}
    session.get("https://example.edu/list", params="xqh=02")
    assert request_call.call_args.args[1] == "https://example.edu/list?xqh=02"
    session.get("https://example.edu/list", params={})
    assert request_call.call_args.args[1] == "https://example.edu/list"

# 合成楼栋 HTTP 400：真实教室响应仍应返回，并明确记录楼栋加载失败。
replay = ClassroomReplay(building_page)
replay.get = Mock(return_value=requests.Response(400, {}, b"bad request"))
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", "02|03"))
assert result["ok"] and len(result["sections"][0]["rooms"]) == 47
assert "400" in result["note"] and len(result["diag"]["building_tries"]) == 2
assert all(item["status"] == 400 for item in result["diag"]["building_tries"])
after_page = gzip.decompress((fixtures / "classroom_after_all.html.gz").read_bytes()).decode("utf-8")
custom_form = gzip.decompress((fixtures / "classroom_custom_form.html.gz").read_bytes()).decode("utf-8")
custom_response = (fixtures / "classroom_custom_search.json").read_text(encoding="utf-8")
after_sections = urp_bridge.parse_classroom_today_html(after_page)["sections"]
assert [len(s["rooms"]) for s in after_sections] == [423, 423, 417, 418, 430, 430, 450, 450, 485, 485]
assert sum(len(s["rooms"]) for s in after_sections) == 4411


class DateReplay(TomorrowReplay):
    def get(self, url, **kwargs):
        if url.endswith("/afTomrrowDate") or url.endswith("/custom"):
            self.calls.append(("GET", url, kwargs))
            body = custom_form if url.endswith("/custom") else self.page
            return requests.Response(200, {}, body.encode("utf-8"), url)
        return super().get(url, **kwargs)

    def post(self, url, **kwargs):
        if url.endswith("/search"):
            self.calls.append(("POST", url, kwargs["data"]))
            return requests.Response(200, {}, custom_response.encode("utf-8"), url)
        return super().post(url, **kwargs)


replay = DateReplay(after_page)
after_date = (urp_bridge.CalendarDate.today() + urp_bridge.timedelta(days=2)).isoformat()
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", date=after_date))
assert result["ok"] and result["diag"]["parsed"]["rooms"] == 4411
assert result["index"].endswith("/afTomrrowDate")
assert len(result["buildings"]) == 17
replay = DateReplay(after_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom(
        "https://example.edu", date="2026-12-09", period=5, week=17))
assert result["ok"], result
assert result["total_count"] == 496 and result["page"] == 1 and result["page_size"] == 10
assert len(result["sections"][0]["rooms"]) == 10 and result["sections"][0]["period"] == 5
assert next(call[2] for call in replay.calls if call[0] == "POST") == {"weeks": "17", "executiveEducationPlanNumber": "",
    "codeCampusListNumber": "02", "wSection": "3/5", "pageNum": 1, "pageSize": 10}
assert result["sections"][0]["rooms"][0] == {"room": "6E113", "capacity": 180,
    "room_number": "6E113", "building": "02|01", "building_name": "纺织学院楼", "campus": "02"}
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    assert not json.loads(urp_bridge.fetch_free_classroom(
        "https://example.edu", date="2026-12-09", period=5, week=0))["ok"]
    # 合成页码不一致：重放第一页作为第二页必须报失败。
    assert not json.loads(urp_bridge.fetch_free_classroom(
        "https://example.edu", date="2026-12-09", period=5, week=17, page=2))["ok"]
    assert not json.loads(urp_bridge.fetch_free_classroom(
        "https://example.edu", date="2026-12-09", period=5, week=20))["ok"]

# 合成首次 500：验证恢复顺序及持久错误，不冒充真实服务端响应。
replay = TomorrowReplay(tomorrow_page)
success = requests.Response(200, {}, tomorrow_page.encode("utf-8"),
    "https://example.edu/student/teachingResources/freeClassroomQuery/tomrrowDate")
replay.get = Mock(side_effect=[requests.Response(500, {}, b"server error"), success])
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", date=tomorrow_date))
assert result["ok"] and [a["status"] for a in result["diag"]["page_tries"]] == [200, 500, 200, 200]
assert replay.calls[0][2] == {"position": "02_n", "xqm": "东区"}
replay.get = Mock(return_value=requests.Response(500, {}, b"server error"))
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", date=tomorrow_date))
assert not result["ok"] and "500" in result["note"] and replay.get.call_count == 2

# 合成重定向传输对象：Response.url 必须保留实际落点，供日期一致性校验使用。
from unittest.mock import MagicMock

transport = MagicMock()
transport.open.return_value.__enter__.return_value.status = 200
transport.open.return_value.__enter__.return_value.headers = {}
transport.open.return_value.__enter__.return_value.read.return_value = b"response"
transport.open.return_value.__enter__.return_value.geturl.return_value = "https://example.edu/login"
with patch.object(requests, "_build_opener", return_value=transport):
    response = original_request(requests.Session(), "GET", "https://example.edu/query")
assert response.url == "https://example.edu/login"

# 合成第二页，仅验证已由网页脚本证实的分页参数与解析流程。
second_page = json.loads(custom_response)
second_page[0]["pageNum"] = 2
replay = DateReplay(after_page)
replay.post = Mock(return_value=requests.Response(200, {}, json.dumps(second_page).encode("utf-8")))
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom(
        "https://example.edu", date="2026-12-09", period=5, week=17, page=2))
assert result["ok"] and result["page"] == 2 and result["total_count"] == 496
assert replay.post.call_args.kwargs["data"]["pageNum"] == 2
# 合成楼栋筛选传输，记录使用真实纺织学院楼第一页，验证teaNum和返回楼栋校验。
replay = DateReplay(after_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), \
     patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom(
        "https://example.edu", building="02|01", date="2026-12-09", period=5, week=17))
assert result["ok"] and result["payload"]["teaNum"] == "01"
assert all(r["building"] == "02|01" for r in result["sections"][0]["rooms"])
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    assert not json.loads(urp_bridge.fetch_free_classroom(
        "https://example.edu", building="02|03", date="2026-12-09", period=5, week=17))["ok"]

# 真实楼号含中文，传输允许使用；重放机械楼页面时仍需拦截楼栋不一致。
replay = ClassroomReplay(building_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    result = json.loads(urp_bridge.fetch_free_classroom("https://example.edu", "02|国教院"))
assert replay.calls[0][2]["position"] == "02_国教院"
assert not result["ok"] and "不一致" in result["note"]
# 安全出口必须暂停未证实筛选有效的数据。此前测试仅验证协议结构与合成故障。
assert not json.loads(urp_bridge.fetch_free_classroom_json(period=5, week=17))["ok"]
assert not json.loads(urp_bridge.fetch_free_classroom_json(building="02|03", date="2099-01-01"))["ok"]
# 合成西区空页面，仅验证校区参数传递和响应校验，不代表真实西区可用性。
replay = ClassroomReplay(empty_page.replace('id="xqh" value="02"', 'id="xqh" value="01"'))
with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|"))
assert result["ok"] and replay.calls[0][2] == {"position": "01_n", "xqm": "西区"}
# xitomo.har 的真实西区明天渲染片段与楼栋列表，仅去除个人导航内容。
west_page = gzip.decompress((fixtures / "classroom_tomorrow_west.html.gz").read_bytes()).decode("utf-8")
west_json = (fixtures / "classroom_buildings_west.json").read_text(encoding="utf-8")
west_sections = urp_bridge.parse_classroom_today_html(west_page)["sections"]
assert [s["period"] for s in west_sections] == list(range(1, 11))
assert [len(s["rooms"]) for s in west_sections] == [205, 205, 179, 179, 202, 201, 233, 233, 251, 251]
assert sum(len(s["rooms"]) for s in west_sections) == 2139
assert len(urp_bridge.parse_classroom_buildings_json(west_json)) == 13
assert set(r["room"] for r in west_sections[0]["rooms"]) != set(r["room"] for r in west_sections[2]["rooms"])


class WestTomorrowReplay(TomorrowReplay):
    def get(self, url, **kwargs):
        if "queryCodeTeaBuildingList" in url:
            self.calls.append(("GET", url, kwargs["params"]))
            assert kwargs["params"] == {"xqh": "01"}
            return requests.Response(200, {}, west_json.encode("utf-8"), url)
        return super().get(url, **kwargs)


replay = WestTomorrowReplay(west_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", tomorrow_date))
assert result["ok"] and result["diag"]["parsed"]["rooms"] == 2139, result
assert result["diag"]["ambiguous_names_removed"] == 7
assert "结果不完整" in result["note"]
assert all(r["room"] != "117" for section in result["sections"] for r in section["rooms"])
assert sum(len(section["rooms"]) for section in result["sections"]) == 1999
assert len(result["buildings"]) == 13 and {b["campus"] for b in result["buildings"]} == {"01"}
assert replay.calls[0] == ("POST", "https://example.edu" + urp_bridge.CLASSROOM_TODAY_PATH,
                           {"position": "01_n", "xqm": "西区"})
assert replay.calls[1][1].endswith("/tomrrowDate") and len(replay.calls) == 3
# 合成校区错配：旧东区会话或初始化被忽略时必须失败，不能展示东区结果。
replay = WestTomorrowReplay(tomorrow_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    failed = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", tomorrow_date))
assert not failed["ok"] and len(replay.calls) == 1
replay = WestTomorrowReplay(west_page)
replay.get = Mock(return_value=requests.Response(200, {}, tomorrow_page.encode("utf-8"),
    "https://example.edu/student/teachingResources/freeClassroomQuery/tomrrowDate"))
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    failed = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", tomorrow_date))
assert not failed["ok"] and "校区" in failed["note"]
with patch.object(urp_bridge, "_classroom_session", side_effect=AssertionError("未验证查询不应联网")):
    assert not json.loads(urp_bridge.fetch_free_classroom_json(building="01|", date=tomorrow_date, period=1, week=15))["ok"]
# xiaftomo.har 第765/799条的真实西区后天响应，保留真实逐节结果。
west_after_page = gzip.decompress((fixtures / "classroom_after_west.html.gz").read_bytes()).decode("utf-8")
west_after_sections = urp_bridge.parse_classroom_today_html(west_after_page)["sections"]
assert [s["period"] for s in west_after_sections] == list(range(1, 11))
assert [len(s["rooms"]) for s in west_after_sections] == [205, 205, 191, 191, 254, 254, 225, 225, 256, 256]
assert sum(len(s["rooms"]) for s in west_after_sections) == 2262
assert west_after_sections != west_sections


class WestAfterReplay(WestTomorrowReplay):
    def get(self, url, **kwargs):
        if url.endswith("/afTomrrowDate"):
            self.calls.append(("GET", url, kwargs))
            return requests.Response(200, {}, self.page.encode("utf-8"), url)
        return super().get(url, **kwargs)


replay = WestAfterReplay(west_after_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", after_date))
assert result["ok"] and result["diag"]["parsed"]["rooms"] == 2262, result
assert result["date"] == after_date and result["index"].endswith("/afTomrrowDate")
assert [s["period"] for s in result["sections"]] == list(range(1, 11))
assert result["diag"]["ambiguous_names_removed"] == 7 and "结果不完整" in result["note"]
assert sum(len(s["rooms"]) for s in result["sections"]) == 2122
assert all(r["room"] != "117" for s in result["sections"] for r in s["rooms"])
assert len(result["buildings"]) == 13 and {b["campus"] for b in result["buildings"]} == {"01"}
assert replay.calls[0] == ("POST", "https://example.edu" + urp_bridge.CLASSROOM_TODAY_PATH,
                           {"position": "01_n", "xqm": "西区"})
assert replay.calls[1][1].endswith("/afTomrrowDate") and len(replay.calls) == 3
# 合成错配及HTTP失败，后天不能被替换为东区结果或成功空表。
replay = WestAfterReplay(west_after_page)
for response in (
    requests.Response(200, {}, after_page.encode("utf-8"),
        "https://example.edu/student/teachingResources/freeClassroomQuery/afTomrrowDate"),
    requests.Response(503, {}, b"unavailable"),
):
    replay.get = Mock(return_value=response)
    with patch.object(urp_bridge, "_classroom_session", return_value=replay):
        failed = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", after_date))
    assert not failed["ok"] and "sections" not in failed
with patch.object(urp_bridge, "_classroom_session", side_effect=AssertionError("未验证查询不应联网")):
    assert not json.loads(urp_bridge.fetch_free_classroom_json(building="01|", date=after_date, period=1, week=15))["ok"]
    assert not json.loads(urp_bridge.fetch_free_classroom_json(building="01|", date=(
        urp_bridge.CalendarDate.today() + urp_bridge.timedelta(days=3)).isoformat()))["ok"]
# xiaftomo111.har 第869/903条：先选西区54号楼，再进入后天。
west_building_empty = gzip.decompress((fixtures / "classroom_west_building_empty.html.gz").read_bytes()).decode("utf-8")
west_building_after = gzip.decompress((fixtures / "classroom_after_west_building.html.gz").read_bytes()).decode("utf-8")
parsed_west_building = urp_bridge.parse_classroom_today_html(west_building_after)
assert [s["period"] for s in parsed_west_building["sections"]] == list(range(1, 11))
assert [len(s["rooms"]) for s in parsed_west_building["sections"]] == [8] * 10
assert parsed_west_building["sections"][0]["rooms"][0] == {"room": "3C402-403", "capacity": 120}


class WestBuildingReplay(WestAfterReplay):
    def post(self, url, **kwargs):
        self.calls.append(("POST", url, kwargs["data"]))
        return requests.Response(200, {}, west_building_empty.encode("utf-8"), url)


replay = WestBuildingReplay(west_building_after)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|54", after_date))
assert result["ok"] and result["diag"]["parsed"]["rooms"] == 80, result
assert result["current"] == "经济学院楼"
assert result["sections"][0]["rooms"][0]["building"] == "01|54"
assert all(r["building_name"] == "经济学院楼" and r["campus"] == "01"
           for s in result["sections"] for r in s["rooms"])
assert sum(len(s["rooms"]) for s in result["sections"]) == 80
assert not result["note"] and "ambiguous_names_removed" not in result["diag"]
assert replay.calls[0] == ("POST", "https://example.edu" + urp_bridge.CLASSROOM_TODAY_PATH,
                           {"position": "01_54", "xqm": "西区"})
assert replay.calls[1][1].endswith("/afTomrrowDate") and len(replay.calls) == 3
# 合成路由回放：以真实楼栋片段测试明天路径，不冒充明天的真实占用。
replay = WestBuildingReplay(west_building_after)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|54", tomorrow_date))
assert result["ok"] and replay.calls[1][1].endswith("/tomrrowDate") and len(replay.calls) == 3
# 请求其他楼栋或初始化后返回不限楼栋，必须拒绝而不能给记录补成目标楼号。
replay = WestBuildingReplay(west_building_after)
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    failed = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|51", after_date))
assert not failed["ok"] and len(replay.calls) == 1
replay = WestBuildingReplay(west_after_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay):
    failed = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|54", after_date))
assert not failed["ok"] and "教学楼" in failed["note"] and "sections" not in failed
# 合成东区路由检查，使用既有真实机械楼片段；不代表明后天实际占用。
replay = TomorrowReplay(building_page)
with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
    result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "02|03", tomorrow_date))
assert result["ok"] and replay.calls[0][2] == {"position": "02_03", "xqm": "东区"}
assert result["sections"][0]["rooms"][0]["building"] == "02|03"
assert len(replay.calls) == 3
# 合成全天编排响应：只验证十节合并、未选择节次仍保留、失败不交付部分状态。
# 这些教室和空闲节次均为合成，不能用来证明学校实际占用。
def synthetic_day_selection(base, building, date, periods, week, term, context):
    context["session"] = object()
    period = int(periods)
    rooms = []
    if period in (1, 3, 7):
        rooms = [{"room":"合成全天教室", "room_number":"synthetic-room", "capacity":0,
                  "building":"02|synthetic", "building_name":"合成教学楼", "campus":"02"}]
    return json.dumps({"ok":True, "sections":[{"period":period,"label":"合成节次","time":"","rooms":rooms}],
                       "buildings":[], "diag":{"pages":[{"page":1,"records":len(rooms),"total":len(rooms)}]}})
with patch.object(urp_bridge, "_fetch_classroom_selection", side_effect=synthetic_day_selection) as operation, \
     patch.object(urp_bridge, "_save_cookies"):
    day_result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "02|03", "2026-12-09",
        week=15, term="2026-2027-1-1", full_day=True, local_filter=True))
assert day_result["ok"] and operation.call_count == 10
assert [s["period"] for s in day_result["sections"] if s["rooms"]] == [1,3,7]
assert all(call.args[1] == "02|" for call in operation.call_args_list)
def synthetic_day_failure(*args):
    if args[3] == "4":
        return json.dumps({"ok":False,"note":"合成第四节失败"})
    return synthetic_day_selection(*args)
with patch.object(urp_bridge, "_fetch_classroom_selection", side_effect=synthetic_day_failure) as operation:
    day_result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "02|", "2026-12-09",
        week=15, term="2026-2027-1-1", full_day=True))
assert not day_result["ok"] and "sections" not in day_result and operation.call_count == 4

# 不受信PR不解密私有目录；其余测试照常执行，明确报告跳过范围。
if (fixtures / "classroom_catalog_ui.json").exists():
    # 用户授权浏览器的新真实证据：明确学期使筛选生效，多节次为同时空闲交集。
    selection_evidence = json.loads((fixtures / "classroom_catalog_ui.json").read_text(encoding="utf-8"))["custom_protocol"]
    class SelectionReplay:
        def __init__(self):
            self.calls = []
        def get(self, url, **kwargs):
            self.calls.append(("GET", url))
            return requests.Response(200, {}, selection_evidence["form"].encode(), url)
        def post(self, url, **kwargs):
            actual = {key: str(value) for key, value in kwargs["data"].items()}
            self.calls.append(("POST", actual.copy()))
            matches = [item for item in selection_evidence["exchanges"] if item["payload"] == actual]
            assert matches, "没有对应真实响应，不能使用其他条件的记录"
            return requests.Response(200, {}, matches[0]["response"].encode(), url)
    replay = SelectionReplay()
    with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
        selected = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "02|20", "2026-12-09",
            week=15, periods="1,2,3", term="2026-2027-1-1"))
    assert selected["ok"], selected
    assert [s["period"] for s in selected["sections"]] == [1, 2, 3]
    assert all(len(s["rooms"]) == 11 for s in selected["sections"])
    assert len(replay.calls) == 2
    # 真实表单和组合响应回放，验证一次全天查询内部只读取一次配置，不跨查询复用。
    shared_context = {}
    replay = SelectionReplay()
    with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies") as save:
        for _ in range(2):
            assert json.loads(urp_bridge._fetch_classroom_selection("https://example.edu", "02|20", "2026-12-09",
                "1,2,3", 15, "2026-2027-1-1", shared_context))["ok"]
    assert sum(call[0] == "GET" for call in replay.calls) == 1 and len(replay.calls) == 3
    assert save.call_count == 0
    assert "A109" not in {r["room"] for r in selected["sections"][0]["rooms"]}
    single = [e for e in selection_evidence["exchanges"] if e["payload"].get("teaNum") == "20"
              and e["payload"]["weeks"] == "15" and e["payload"]["wSection"] in ("3/1", "3/3")]
    assert [json.loads(e["response"])[0]["pageContext"]["totalCount"] for e in single] == [30, 25]
    assert "A109" in {r["classroomName"] for r in json.loads(single[0]["response"])[0]["records"]}
    assert "A109" not in {r["classroomName"] for r in json.loads(single[1]["response"])[0]["records"]}
    assert "3_15_3" in selection_evidence["detail"]["occupied"]
    assert "3_15_1" not in selection_evidence["detail"]["occupied"]
    replay = SelectionReplay()
    with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
        selected = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|54", "2026-12-16",
            week=16, periods="1,2,3", term="2026-2027-1-1", local_filter=True))
    assert selected["ok"], selected
    assert [p["records"] for p in selected["diag"]["pages"]] == [50,50,50,25]
    assert len(replay.calls) == 5 and selected["total_count"] == 168
    assert all(len(section["rooms"]) == 168 for section in selected["sections"])
    assert all(r["campus"] == "01" and r["building"] != "01|100" for r in selected["sections"][0]["rooms"])
    # 合成同楼不同标识但同名同容量，按用户规则合并；不冒充真实占用证据。
    synthetic_duplicate = json.loads(selection_evidence["exchanges"][3]["response"])
    a = synthetic_duplicate[0]["records"][0]
    b = json.loads(json.dumps(a))
    b["id"]["classroomNumber"] += "-synthetic-alias"
    synthetic_duplicate[0].update(records=[a,b], pageNum=1, pageSize=50)
    synthetic_duplicate[0]["pageContext"]["totalCount"] = 2
    with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"), patch.object(
            replay, "post", return_value=requests.Response(200, {}, json.dumps(synthetic_duplicate).encode())):
        merged = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "02|20", "2026-12-09",
            week=15, periods="1,2,3", term="2026-2027-1-1"))
    assert merged["ok"] and merged["total_count"] == 1
    # 合成故障：重复第一页、后页HTTP失败、错误学期和非法节次必须整体失败，不返回部分空闲。
    real_post = replay.post
    def repeat_page(url, **kwargs):
        kwargs["data"] = dict(kwargs["data"], pageNum=1)
        return real_post(url, **kwargs)
    with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(replay, "post", side_effect=repeat_page):
        failed = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", "2026-12-16",
            week=16, periods="1,2,3", term="2026-2027-1-1"))
    assert not failed["ok"] and "sections" not in failed
    first_real = [e for e in selection_evidence["exchanges"] if e["payload"]["codeCampusListNumber"] == "01"
                  and e["payload"]["pageSize"] == "50" and e["payload"]["pageNum"] == "1"][0]
    with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(replay, "post", side_effect=[
            requests.Response(200, {}, first_real["response"].encode()), requests.Response(500, {}, b"synthetic failure")]):
        failed = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", "2026-12-16",
            week=16, periods="1,2,3", term="2026-2027-1-1"))
    assert not failed["ok"] and "sections" not in failed and "500" in failed["note"]
    with patch.object(urp_bridge, "_classroom_session", return_value=replay):
        for args in [{"periods":"1,1"}, {"periods":"11"}, {"term":"不存在的学期"}, {"week":25}]:
            options = dict(week=16, periods="1,2,3", term="2026-2027-1-1")
            options.update(args)
            assert not json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|", "2026-12-16", **options))["ok"]
    # 真实UI归属表分页采集：两校区761条。它只描述归属，不能充当空闲响应。
    catalog_ui = json.loads((fixtures / "classroom_catalog_ui.json").read_text(encoding="utf-8"))
    assert [sum(len(p["rows"]) for p in g["pages"]) for g in catalog_ui["observations"]] == [496, 265]
    for group in catalog_ui["observations"]:
        expected = 1
        for captured in group["pages"]:
            assert captured["first"] == expected
            assert captured["last"] - captured["first"] + 1 == len(captured["rows"])
            expected = captured["last"] + 1
        assert expected == group["pages"][0]["total"] + 1
    # 新采集的真实单楼容量版本仅在原楼栋验证后加入别名，不能猜测其他容量。
    import copy
    for observation in catalog_ui["capacity_observations"]:
        sections = copy.deepcopy(observation["sections"])
        assert urp_bridge._classroom_assign_catalog(sections, observation["campus"]) == 0
        assert all(room["building"] == observation["building"]
                   for section in sections for room in section["rooms"])
    # 真实综合数据只请求校区整表；楼栋清单内置，不再发辅助列表请求。
    replay = WestAfterReplay(west_after_page)
    with patch.object(urp_bridge, "_classroom_session", return_value=replay), patch.object(urp_bridge, "_save_cookies"):
        result = json.loads(urp_bridge.fetch_free_classroom_json("https://example.edu", "01|54", after_date, local_filter=True))
    assert result["ok"] and len(replay.calls) == 2, "综合目录回放失败"
    assert replay.calls[0][2] == {"position": "01_n", "xqm": "西区"}
    assert len(result["buildings"]) == 12
    mapped = [r for section in result["sections"] for r in section["rooms"]]
    assert len(mapped) == 2192 and {r["campus"] for r in mapped} == {"01"}
    assert any(r["building"] == "01|54" and r["room"] == "3C302" for r in mapped)
    assert any(r["room"] == "117" and r["capacity"] == 160 and r["building"] == "01|54" for r in mapped)
    assert any(r["room"] == "117" and r["capacity"] == 120 and r["building"] == "01|55" for r in mapped)
    assert sum(r["building_name"] == "场地归属待确认" for r in mapped) == 120
    # 本地切楼只筛选同一真实响应；不能把目录中存在但不在空闲响应的教室补入。
    known_buildings, known_index = urp_bridge._classroom_catalog()
    assert len(known_buildings) == 28
    assert all(b["value"] not in ("01|100", "02|200") for b in known_buildings)
    assert all(r.get("building") not in ("01|100", "02|200") for r in mapped)
    assert len(known_index[("01", "117")]) == 2
    # 合成未知名称和容量变化：都不能获得猜测归属，亦不能变成成功空闲条目。
    synthetic_sections = [{"period":1,"rooms":[{"room":"合成未知教室","capacity":10},
        {"room":"3C302","capacity":9999},{"room":"117","capacity":160}]}]
    assert urp_bridge._classroom_assign_catalog(synthetic_sections,"01") == 2
    assert len(synthetic_sections[0]["rooms"]) == 1
    assert synthetic_sections[0]["rooms"][0]["building"] == "01|54"
    # 同楼重复合并；跨楼记录保留在目录，空闲响应归属不明时不分配给任一楼。
    east_sections = urp_bridge.parse_classroom_today_html(tomorrow_page)["sections"]
    assert urp_bridge._classroom_assign_catalog(east_sections, "02") == 0
    assert any(r["room"] == "织造实验室" and r["building_name"] == "教室归属待确认"
        for section in east_sections for r in section["rooms"])
    assert len({r["building"] for r in known_index[("02", "织造实验室")]}) == 2
    assert any(r["room"] == "A302" and r["capacity"] is None
        for section in east_sections for r in section["rooms"])
else:
    import os
    assert os.environ.get("ALLOW_PRIVATE_CATALOG_SKIP") == "1", "私有目录未恢复"
    print("SKIPPED PRIVATE CATALOG CHECKS: PR has no decryption key")
# 远程验证码识别已移除：手输验证码只请求教务域，不可退回远程识别。
# 以下 JPEG、令牌、登录响应均为合成，仅验证请求路由，不代表真实登录成功。
manual_base = "https://manual-login.example.edu"
manual_session = Mock()
manual_session.headers = {}
manual_session.get.side_effect = [
    requests.Response(200, {}, b"\xff\xd8synthetic-image"),
    requests.Response(200, {}, b'<input id="tokenValue" value="synthetic-token">'),
]
manual_session.post.return_value = requests.Response(302, {"Location": manual_base + "/index"}, b"")
with patch.dict(urp_bridge._SESSIONS, {}, clear=True), \
     patch.object(urp_bridge, "_new_session", return_value=manual_session), \
     patch.object(urp_bridge, "_save_cookies"):
    assert schedule_bridge.urp_captcha(manual_base) == b"\xff\xd8synthetic-image"
    assert urp_bridge.login(manual_base, "synthetic-account", "synthetic-password", "a1b2") == "OK"
    assert [call.args[0] for call in manual_session.get.call_args_list] == [
        manual_base + "/img/captcha.jpg", manual_base + "/login"]
    manual_session.post.assert_called_once()
    sent = manual_session.post.call_args
    assert sent.args[0] == manual_base + "/j_spring_security_check"
    assert sent.kwargs["data"]["j_captcha"] == "a1b2"
    assert sent.kwargs["data"]["tokenValue"] == "synthetic-token"
with patch("urllib.request.urlopen", side_effect=AssertionError("配置查询不许联网")):
    config = json.loads(urp_bridge.server_config_json(manual_base))
    assert config["urpBase"] == manual_base
    assert not any(key.lower().startswith("ocr") for key in config)
for removed in ["fetch_captcha_auto", "recognize_only", "login_auto", "login_auto_json",
                "ocr_available", "ocr_configure", "ocr_status", "ocr_status_json"]:
    assert not hasattr(urp_bridge, removed), "远程 OCR 入口未删除：" + removed
for module in ["captcha_ocr", "ocr_probe"]:
    assert not (Path("App/Resources/python") / (module + ".py")).exists()
# 全日查询汇总必须保留每节实际请求计时，不能在聚合时丢掉阶段证据。
# 合成十节结果，只验证诊断聚合，不代表真实空闲状态。
def synthetic_timed_period(base, building, date, periods, week, term, context):
    p = int(periods)
    context["session"] = Mock()
    return json.dumps({"ok": True, "sections": [{"period": p, "rooms": []}], "buildings": [],
                       "diag": {"pages": [1], "request_timings": [{"stage": "合成分页", "elapsed_ms": p}]}})
with patch.object(urp_bridge, "_fetch_classroom_selection", side_effect=synthetic_timed_period), \
     patch.object(urp_bridge, "_save_cookies"):
    timed_day = json.loads(urp_bridge._fetch_classroom_day("https://example.edu", "02|", "2026-12-10", 15, "synthetic-term"))
assert timed_day["ok"] and len(timed_day["diag"]["periods"]) == 10
assert [p["request_timings"][0]["elapsed_ms"] for p in timed_day["diag"]["periods"]] == list(range(1, 11))
# 合成会话：教室查询不应先请求课表探活；实际页面仍由既有回放验证登录重定向。
with patch.dict(urp_bridge._SESSIONS, {"https://example.edu": {"session": manual_session, "token": ""}}, clear=True), \
     patch.object(urp_bridge, "_login_ok", side_effect=AssertionError("不许额外探活")):
    assert urp_bridge._classroom_session("https://example.edu") is manual_session
with patch.dict(urp_bridge._SESSIONS, {}, clear=True), \
     patch.object(urp_bridge, "_new_session", return_value=manual_session), \
     patch.object(urp_bridge, "_load_cookies", return_value=True), \
     patch.object(urp_bridge, "_login_ok", side_effect=AssertionError("不许额外探活")):
    assert urp_bridge._classroom_session("https://example.edu") is manual_session
with patch.dict(urp_bridge._SESSIONS, {}, clear=True), \
     patch.object(urp_bridge, "_load_cookies", return_value=False):
    try:
        urp_bridge._classroom_session("https://example.edu")
        raise AssertionError("没有本地登录凭据必须请求重新登录")
    except RuntimeError as error:
        assert str(error) == "NEED_CAPTCHA"
# 传输压缩：回放既有真实明天 HTML 的 gzip 字节，不能把损坏正文解释为空教室。
transport = MagicMock()
wire_response = transport.open.return_value.__enter__.return_value
wire_response.status = 200
wire_response.headers = {"Content-Encoding": "gzip"}
wire_response.read.return_value = (fixtures / "classroom_tomorrow_all.html.gz").read_bytes()
wire_response.geturl.return_value = "https://example.edu/tomorrow"
with patch.object(requests, "_build_opener", return_value=transport):
    compressed = original_request(requests.Session(), "GET", "https://example.edu/tomorrow")
assert compressed.text == tomorrow_page
assert urp_bridge.parse_classroom_today_html(compressed.text) == urp_bridge.parse_classroom_today_html(tomorrow_page)
assert transport.open.call_args.args[0].get_header("Accept-encoding") == "gzip"
# 合成无压缩响应：服务端未压缩时原样兼容；显式 identity 必须覆盖默认请求头。
wire_response.headers = {}
wire_response.read.return_value = b"synthetic-plain-response"
with patch.object(requests, "_build_opener", return_value=transport):
    plain = original_request(requests.Session(), "GET", "https://example.edu/plain", headers={"Accept-Encoding": "identity"})
assert plain.content == b"synthetic-plain-response"
assert transport.open.call_args.args[0].get_header("Accept-encoding") == "identity"
# 合成错误页和损坏响应，分别校验 HTTP 状态保留和严格失败。
import io
import urllib.error
error = urllib.error.HTTPError("https://example.edu/error", 500, "合成失败", {"Content-Encoding": "gzip"},
                               io.BytesIO(gzip.compress(b"synthetic-error-page")))
transport.open.side_effect = error
with patch.object(requests, "_build_opener", return_value=transport):
    failed = original_request(requests.Session(), "GET", "https://example.edu/error")
assert failed.status_code == 500 and failed.content == b"synthetic-error-page"
transport.open.side_effect = None
wire_response.headers = {"content-encoding": "gzip"}
wire_response.read.return_value = b"synthetic-broken-gzip"
with patch.object(requests, "_build_opener", return_value=transport):
    try:
        original_request(requests.Session(), "GET", "https://example.edu/broken")
        raise AssertionError("损坏压缩正文必须失败")
    except RuntimeError as error:
        assert "压缩数据损坏" in str(error)
# 合成超时：保留可辨识错误类型，并仅记录阶段与耗时，不记录请求正文、Cookie 或账号。
transport.open.side_effect = urllib.error.URLError(TimeoutError("synthetic timeout"))
with patch.object(requests, "_build_opener", return_value=transport):
    try:
        original_request(requests.Session(), "GET", "https://example.edu/timeout")
        raise AssertionError("超时必须失败")
    except TimeoutError:
        pass
slow = Mock()
slow.get.side_effect = TimeoutError("synthetic timeout")
timing = {}
try:
    urp_bridge._classroom_request(slow, "get", "https://example.edu/private", timing, "合成日期页", timeout=30)
    raise AssertionError("超时必须失败")
except TimeoutError as error:
    assert "合成日期页" in str(error)
assert set(timing["request_timings"][0]) == {"stage", "error_type", "elapsed_ms"}
assert timing["request_timings"][0]["elapsed_ms"] >= 0
# TLS 配置可复用，但校验/不校验的上下文必须隔离；不复用网络连接和会话。
requests._tls_context.cache_clear()
verified = requests._tls_context(False)
unverified = requests._tls_context(True)
assert requests._tls_context(False) is verified
assert verified is not unverified and verified.check_hostname is True and unverified.check_hostname is False
print("ALL PYTHON CHECKS PASSED")
