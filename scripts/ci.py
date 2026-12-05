#!/usr/bin/env python3
"""CI 闭环工具：查最近一次 Actions 运行、等它结束、把失败日志抓回来。

用法（在本仓库根目录）：
    python scripts/ci.py status          # 看最新一次运行
    python scripts/ci.py watch           # 阻塞等最新一次跑完，然后打印失败摘要
    python scripts/ci.py logs <run_id>   # 抓指定 run 的日志并打印失败摘要

Token 来源（任选其一）：
    · 环境变量 GITHUB_TOKEN
    · --token-file 指定的文件
    · 默认 C:\\Users\\wangy\\Documents\\deepseek-harness\\default-workspace\\.proxy\\github_token.txt

需要的 token 权限：Actions: Read（只读日志就够）。
"""
import argparse
import io
import json
import os
import re
import ssl
import subprocess
import sys
import time
import urllib.request
import zipfile

PROXY = os.environ.get("DSH_GH_PROXY", "http://127.0.0.1:7899")
DEFAULT_TOKEN_FILE = (
    r"C:\Users\wangy\Documents\deepseek-harness\default-workspace\.proxy\github_token.txt"
)
API = "https://api.github.com"

_opener = urllib.request.build_opener(
    urllib.request.ProxyHandler({"http": PROXY, "https": PROXY})
)


def _token(path=None):
    tok = os.environ.get("GITHUB_TOKEN", "").strip()
    if tok:
        return tok
    p = path or DEFAULT_TOKEN_FILE
    if os.path.exists(p):
        return open(p, encoding="utf-8").read().strip()
    return ""


def _req(url, token, accept="application/vnd.github+json", raw=False):
    r = urllib.request.Request(url, headers={
        "Authorization": f"Bearer {token}",
        "Accept": accept,
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "schedr-ci",
    })
    with _opener.open(r, timeout=60) as resp:
        data = resp.read()
    return data if raw else json.loads(data)


def repo_slug():
    try:
        url = subprocess.check_output(
            ["git", "remote", "get-url", "origin"],
            text=True, stderr=subprocess.DEVNULL,
        ).strip()
    except Exception:
        sys.exit("本仓库还没有 origin 远程。先执行：git remote add origin <url>")
    m = re.search(r"github\.com[:/]+([^/]+)/([^/.]+)", url)
    if not m:
        sys.exit(f"无法从 remote 解析 owner/repo: {url}")
    return m.group(1), m.group(2)


def latest_run(owner, repo, token, branch=None):
    q = f"?per_page=1" + (f"&branch={branch}" if branch else "")
    data = _req(f"{API}/repos/{owner}/{repo}/actions/runs{q}", token)
    runs = data.get("workflow_runs", [])
    return runs[0] if runs else None


def show(run):
    print(f"  run #{run['run_number']}  id={run['id']}")
    print(f"  {run['name']}  branch={run['head_branch']}  sha={run['head_sha'][:7]}")
    print(f"  status={run['status']}  conclusion={run.get('conclusion')}")
    print(f"  {run['html_url']}")


FAIL_PATTERNS = re.compile(
    r"(error:|fatal error|FAILED|failed|✗|error \[E|Undefined symbols|"
    r"does not conform|ambiguous|cannot find|no such module|BUILD FAILED)",
    re.I,
)


def summarize_zip(blob):
    zf = zipfile.ZipFile(io.BytesIO(blob))
    names = zf.namelist()
    print(f"  日志文件 {len(names)} 个")
    total = 0
    for name in names:
        try:
            text = zf.read(name).decode("utf-8", "replace")
        except Exception:
            continue
        lines = text.splitlines()
        hits = [i for i, l in enumerate(lines) if FAIL_PATTERNS.search(l)]
        if not hits:
            continue
        print(f"\n===== {name} =====")
        shown = 0
        for i in hits:
            if shown >= 40:
                print("  ... 还有更多，见完整日志")
                break
            lo, hi = max(0, i - 2), min(len(lines), i + 3)
            for j in range(lo, hi):
                mark = ">>" if j == i else "  "
                print(f"{mark} {lines[j][:300]}")
            shown += 1
            total += 1
    if total == 0:
        print("  未匹配到错误行（可能只是测试失败，检查完整日志）")


def cmd_status(args, token, owner, repo):
    run = latest_run(owner, repo, token)
    if not run:
        print("还没有任何 workflow 运行")
        return 1
    show(run)
    return 0


def cmd_watch(args, token, owner, repo):
    run = latest_run(owner, repo, token)
    if not run:
        print("还没有任何 workflow 运行")
        return 1
    print("等待运行结束…")
    show(run)
    rid = run["id"]
    for _ in range(180):
        cur = _req(f"{API}/repos/{owner}/{repo}/actions/runs/{rid}", token)
        if cur["status"] == "completed":
            print(f"\n结论: {cur['conclusion']}")
            if cur["conclusion"] == "success":
                return 0
            blob = _req(
                f"{API}/repos/{owner}/{repo}/actions/runs/{rid}/logs",
                token, accept="application/vnd.github+json", raw=True,
            )
            summarize_zip(blob)
            return 1
        time.sleep(10)
    print("超时")
    return 1


def cmd_logs(args, token, owner, repo):
    blob = _req(
        f"{API}/repos/{owner}/{repo}/actions/runs/{args.run_id}/logs",
        token, raw=True,
    )
    summarize_zip(blob)
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["status", "watch", "logs"])
    ap.add_argument("run_id", nargs="?")
    ap.add_argument("--token-file")
    args = ap.parse_args()

    token = _token(args.token_file)
    if not token:
        sys.exit("没有 token：设置 GITHUB_TOKEN 或用 --token-file 指定")
    owner, repo = repo_slug()
    print(f"仓库: {owner}/{repo}")
    if args.cmd == "status":
        sys.exit(cmd_status(args, token, owner, repo))
    if args.cmd == "watch":
        sys.exit(cmd_watch(args, token, owner, repo))
    if not args.run_id:
        sys.exit("logs 需要 run_id")
    sys.exit(cmd_logs(args, token, owner, repo))


if __name__ == "__main__":
    main()
