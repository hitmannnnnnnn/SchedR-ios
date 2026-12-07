#!/usr/bin/env python3
"""CI 闭环工具：查最近一次 Actions 运行、等它结束、把失败日志抓回来。

用法（在本仓库根目录，或任意目录加 --repo）：
    python scripts/ci.py status          # 看最新一次运行
    python scripts/ci.py watch           # 阻塞等最新一次跑完，然后打印失败摘要
    python scripts/ci.py logs <run_id>   # 抓指定 run 的日志并打印失败摘要

Token 来源（按顺序查找，都没有就匿名只读）：
    · 环境变量 GITHUB_TOKEN / GH_TOKEN
    · --token-file 指定的文件
    · 工作区 .tools/github_token.txt（仓库上一级目录）

匿名只读够用来看 status/watch（公开仓库 60 次/小时）；
logs 必须带 token（Actions 日志接口要求鉴权）。
"""
import argparse
import io
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
import zipfile

DEFAULT_PROXY = os.environ.get("DSH_GH_PROXY", "http://127.0.0.1:7898")
API = "https://api.github.com"
TOKEN_NAMES = ("GITHUB_TOKEN", "GH_TOKEN")


def _opener(proxy):
    if not proxy:
        return urllib.request.build_opener()
    return urllib.request.build_opener(
        urllib.request.ProxyHandler({"http": proxy, "https": proxy})
    )


def _token(path=None, repo=None):
    for name in TOKEN_NAMES:
        tok = os.environ.get(name, "").strip()
        if tok:
            return tok
    candidates = []
    if path:
        candidates.append(path)
    if repo:
        # <repo>/../.tools/github_token.txt  以及 <repo>/.tools/github_token.txt
        candidates.append(os.path.join(os.path.dirname(repo), ".tools", "github_token.txt"))
        candidates.append(os.path.join(repo, ".tools", "github_token.txt"))
    home = os.path.expanduser("~")
    candidates.append(os.path.join(home, ".dsh", "github_token.txt"))
    for p in candidates:
        if p and os.path.exists(p):
            return open(p, encoding="utf-8").read().strip()
    return ""


def _request(url, token, accept="application/vnd.github+json", raw=False, proxy=None,
             attempts=4):
    headers = {
        "Accept": accept,
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "schedr-ci",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    opener = _opener(proxy)
    last = None
    for i in range(attempts):
        req = urllib.request.Request(url, headers=headers)
        try:
            with opener.open(req, timeout=60) as resp:
                data = resp.read()
            return data if raw else json.loads(data)
        except urllib.error.HTTPError as e:
            if e.code == 401:
                sys.exit("GitHub 返回 401：token 无效或已过期")
            if e.code == 403:
                sys.exit("GitHub 返回 403：限流或权限不足（匿名只读 60 次/小时，logs 需要 token）")
            if e.code == 404:
                sys.exit(f"GitHub 返回 404：{url}（仓库私有、或 run 不存在、或没有 Actions 权限）")
            if e.code >= 500 and i + 1 < attempts:
                last = e
            else:
                raise
        except Exception as e:  # 代理抖动、TLS EOF、超时：都当可重试
            last = e
            if i + 1 >= attempts:
                raise
        time.sleep(2 + 2 * i)
    raise last


def _remote_url_from_config(repo_dir):
    cfg = os.path.join(repo_dir, ".git", "config")
    if not os.path.exists(cfg):
        return None
    text = open(cfg, encoding="utf-8", errors="replace").read()
    m = re.search(r'\[remote "origin"\][^\[]*?url\s*=\s*(\S+)', text, re.S)
    return m.group(1).strip() if m else None


def _find_repo(start):
    """从 start 往上找带 .git 的目录。"""
    cur = os.path.abspath(start)
    while True:
        if os.path.isdir(os.path.join(cur, ".git")):
            return cur
        parent = os.path.dirname(cur)
        if parent == cur:
            return None
        cur = parent


def repo_slug(repo_dir=None):
    url = None
    found = _find_repo(repo_dir or os.getcwd())
    if found:
        url = _remote_url_from_config(found)
    if not url:
        try:
            url = subprocess.check_output(
                ["git", "remote", "get-url", "origin"],
                text=True, stderr=subprocess.DEVNULL,
            ).strip()
        except Exception:
            sys.exit("找不到 origin 远程：确认在仓库目录里，或用 --repo 指定")
    m = re.search(r"github\.com[:/]+([^/]+)/([^/.]+)", url)
    if not m:
        sys.exit(f"无法从 remote 解析 owner/repo: {url}")
    return m.group(1), m.group(2)


def latest_run(owner, repo, token, branch=None, proxy=None):
    q = "?per_page=1" + (f"&branch={branch}" if branch else "")
    data = _request(f"{API}/repos/{owner}/{repo}/actions/runs{q}", token, proxy=proxy)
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


def cmd_status(args, token, owner, repo, proxy):
    run = latest_run(owner, repo, token, proxy=proxy)
    if not run:
        print("还没有任何 workflow 运行")
        return 1
    show(run)
    return 0


def cmd_watch(args, token, owner, repo, proxy):
    run = latest_run(owner, repo, token, proxy=proxy)
    if not run:
        print("还没有任何 workflow 运行")
        return 1
    print("等待运行结束…")
    show(run)
    rid = run["id"]
    for _ in range(180):
        cur = _request(f"{API}/repos/{owner}/{repo}/actions/runs/{rid}", token, proxy=proxy)
        if cur["status"] == "completed":
            print(f"\n结论: {cur['conclusion']}")
            if cur["conclusion"] == "success":
                return 0
            if not token:
                print("  没 token，抓不到日志；设置 GITHUB_TOKEN 后再跑 logs")
                return 1
            blob = _request(
                f"{API}/repos/{owner}/{repo}/actions/runs/{rid}/logs",
                token, raw=True, proxy=proxy,
            )
            summarize_zip(blob)
            return 1
        time.sleep(10)
    print("超时")
    return 1


def cmd_logs(args, token, owner, repo, proxy):
    if not args.run_id:
        sys.exit("logs 需要 run_id")
    if not token:
        sys.exit("logs 需要 token：设置 GITHUB_TOKEN 或放一个 .tools/github_token.txt")
    blob = _request(
        f"{API}/repos/{owner}/{repo}/actions/runs/{args.run_id}/logs",
        token, raw=True, proxy=proxy,
    )
    summarize_zip(blob)
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["status", "watch", "logs"])
    ap.add_argument("run_id", nargs="?")
    ap.add_argument("--token-file")
    ap.add_argument("--repo", help="仓库目录（默认当前目录）")
    ap.add_argument("--proxy", default=DEFAULT_PROXY, help=f"默认 {DEFAULT_PROXY}，传空字符串可直连")
    ap.add_argument("--branch")
    args = ap.parse_args()

    repo_dir = os.path.abspath(args.repo or os.getcwd())
    owner, repo = repo_slug(repo_dir)
    token = _token(args.token_file, repo_dir)
    proxy = args.proxy or None
    print(f"仓库: {owner}/{repo}   认证: {'token' if token else '匿名只读'}   代理: {proxy or '直连'}")
    try:
        if args.cmd == "status":
            sys.exit(cmd_status(args, token, owner, repo, proxy))
        if args.cmd == "watch":
            sys.exit(cmd_watch(args, token, owner, repo, proxy))
        sys.exit(cmd_logs(args, token, owner, repo, proxy))
    except urllib.error.URLError as e:
        sys.exit(f"网络失败（代理 {proxy or '直连'}）：{e}。代理没在跑就先执行 .tools\\start-proxy.ps1")


if __name__ == "__main__":
    main()
