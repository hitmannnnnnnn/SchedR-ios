# -*- coding: utf-8 -*-
"""OCR 服务探测：健康状态、样本统计、性能指标。

── 为什么单独一个模块 ────────────────────────────────────────────

这个服务的接口分散在三处（/health、/stats、未来的 /metrics），
而且都要带 X-Token、都要处理超时与重试。塞进 urp_bridge 会让
那个文件更臃肿，单独抽出来边界更清楚。

── 性能字段的现状（2026-11-26 实测）────────────────────────────

    /health   ✅ 200  {"ok","pool","samples","sessions","ts"}
    /stats    ✅ 200  {"by_day","by_source","ok4","ok4_rate",...}
    /metrics  ❌ 404
    /perf     ❌ 404
    /status   ❌ 404

也就是说**服务器还没有暴露 CPU / 内存 / 磁盘 / 网络**。
本模块把这些字段一律留 None，界面显示「待接入」，
绝不用假数字填充。等服务端加了 /metrics，这里改一行就能接上。
"""
import json
import time
import urllib.error
import urllib.request

_UA = "tgu-captcha-client/1.0"


def _get(base, token, path, timeout=6, tries=1):
    """带重试的 GET，返回 (dict|None, 耗时ms, 错误)。

    ★ 默认超时从 12s 降到 6s、重试从 2 次降到 1 次。
    原来 12×2 = 24 秒才报错，再加 /metrics 的 8 秒，
    一次刷新要空等 32 秒 —— 界面表现就是「一直转圈刷不出来」。
    服务端负载高时（TCP 通但应用层不响应），等再久也拿不到数据，
    不如早点失败、把「不可达」如实显示出来。
    """
    url = base.rstrip("/") + path
    headers = {"X-Token": token, "User-Agent": _UA}
    last = ""
    t0 = time.time()
    for i in range(tries):
        try:
            req = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read().decode("utf-8", "replace")
                return json.loads(raw), int((time.time() - t0) * 1000), ""
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None, int((time.time() - t0) * 1000), "NOT_IMPLEMENTED"
            if e.code == 401:
                return None, int((time.time() - t0) * 1000), "TOKEN_INVALID"
            last = "HTTP %d" % e.code
        except Exception as e:
            last = "%s" % type(e).__name__
        if i < tries - 1:
            time.sleep(0.8)
    return None, int((time.time() - t0) * 1000), last


def probe(base, token):
    """探测 OCR 服务，返回界面可直接用的扁平字典。

    字段命名跟 Kotlin 的 ServerConfig 对齐，避免两边各起一套名字。
    拿不到的值为 None / -1，界面据此显示「待接入」或「—」。
    """
    out = {
        "ok": False,
        "reachable": False,
        # 健康
        "healthOk": False,
        "pool": "",
        "sessions": -1,
        "samples": -1,
        "healthMs": -1,
        "healthErr": "",
        # 统计
        "ok4": -1,
        "ok4Rate": -1.0,
        "totalSamples": -1,
        "autoAccuracy": -1.0,
        "autoLabeled": -1,
        "manualAccuracy": -1.0,
        "manualLabeled": -1,
        "samplesToday": -1,
        "statsMs": -1,
        "statsErr": "",
        # 性能（服务端暂无接口，全为 None）
        "cpuPercent": None,
        "cpuLimitPercent": None,
        "memUsedMb": None,
        "memLimitMb": None,
        "diskUsedMb": None,
        "diskLimitMb": None,
        "netDownMb": None,
        "netUpMb": None,
        "uptimeSeconds": None,
        "perfAvailable": False,
        "perfErr": "",
        # 服务端元信息
        "version": "",
        "serverTime": "",
    }

    if not base:
        out["healthErr"] = "未配置 OCR 地址"
        return out

    # ── /health
    h, hms, herr = _get(base, token, "/health")
    out["healthMs"] = hms
    if h:
        out["reachable"] = True
        out["healthOk"] = bool(h.get("ok"))
        out["pool"] = str(h.get("pool") or "")
        out["sessions"] = int(h.get("sessions") or 0)
        out["samples"] = int(h.get("samples") or 0)
        ts = h.get("ts")
        if ts:
            try:
                out["serverTime"] = time.strftime(
                    "%Y-%m-%d %H:%M:%S", time.localtime(int(ts))
                )
            except Exception:
                pass
    else:
        out["healthErr"] = herr

    # ── /stats
    s, sms, serr = _get(base, token, "/stats")
    out["statsMs"] = sms
    if s:
        out["ok4"] = int(s.get("ok4") or 0)
        out["ok4Rate"] = float(s.get("ok4_rate") or 0.0)
        out["totalSamples"] = int(s.get("total_samples") or 0)

        by_src = s.get("by_source") or {}
        auto = by_src.get("auto_login") or {}
        manual = by_src.get("manual") or {}
        if auto:
            out["autoAccuracy"] = float(auto.get("accuracy") or 0.0)
            out["autoLabeled"] = int(auto.get("labeled") or 0)
        if manual:
            out["manualAccuracy"] = float(manual.get("accuracy") or 0.0)
            out["manualLabeled"] = int(manual.get("labeled") or 0)

        # 今天的样本数：by_day 的 key 是 yyyymmdd
        by_day = s.get("by_day") or {}
        today_key = time.strftime("%Y%m%d")
        out["samplesToday"] = int(by_day.get(today_key) or 0)
    else:
        out["statsErr"] = serr

    # ── /metrics（服务端尚未实现，404 是预期结果）
    m, mms, merr = _get(base, token, "/metrics", timeout=8, tries=1)
    if m:
        out["perfAvailable"] = True
        out["cpuPercent"] = _f(m.get("cpu_percent"))
        out["cpuLimitPercent"] = _f(m.get("cpu_limit_percent"))
        out["memUsedMb"] = _f(m.get("mem_used_mb"))
        out["memLimitMb"] = _f(m.get("mem_limit_mb"))
        out["diskUsedMb"] = _f(m.get("disk_used_mb"))
        out["diskLimitMb"] = _f(m.get("disk_limit_mb"))
        out["netDownMb"] = _f(m.get("net_down_mb"))
        out["netUpMb"] = _f(m.get("net_up_mb"))
        out["uptimeSeconds"] = _f(m.get("uptime_seconds"))
        out["version"] = str(m.get("version") or "")
    else:
        out["perfErr"] = "服务端未提供 /metrics 接口" if merr == "NOT_IMPLEMENTED" else merr

    out["ok"] = out["healthOk"]
    return out


def _f(v):
    try:
        return float(v)
    except Exception:
        return None
