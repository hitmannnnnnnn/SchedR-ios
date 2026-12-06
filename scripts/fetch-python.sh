#!/usr/bin/env bash
# 准备 iOS 用的 CPython 运行时（可重复执行，已准备好就直接退出）。
#
# 产物：
#   Frameworks/Python.xcframework/            交给 Xcode 链接 + 嵌入
#   App/Resources/pyhome/lib/python3.12/      打包进 App 的标准库
#
# 两者都在 .gitignore 里，不进仓库。
set -euo pipefail

PY_VER="3.12"
PY_BUILD="b13"
URL="https://github.com/beeware/Python-Apple-support/releases/download/${PY_VER}-${PY_BUILD}/Python-${PY_VER}-iOS-support.${PY_BUILD}.tar.gz"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRAMEWORKS="$ROOT/Frameworks"
PYHOME="$ROOT/App/Resources/pyhome"
STDLIB="$PYHOME/lib/python${PY_VER}"
CACHE_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
TARBALL="$CACHE_DIR/python-ios-support-${PY_VER}-${PY_BUILD}.tar.gz"

if [ -d "$FRAMEWORKS/Python.xcframework" ] && [ -d "$STDLIB" ]; then
  echo "==> 已准备好，跳过"
  du -sh "$FRAMEWORKS/Python.xcframework" "$STDLIB" 2>/dev/null || true
  exit 0
fi

echo "==> 下载 $URL"
if [ ! -f "$TARBALL" ]; then
  curl -fL --retry 3 --retry-delay 2 -o "$TARBALL" "$URL"
fi
ls -lh "$TARBALL"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo "==> 解压"
tar -xzf "$TARBALL" -C "$WORK"

mkdir -p "$FRAMEWORKS"
rm -rf "$FRAMEWORKS/Python.xcframework"
mv "$WORK/Python.xcframework" "$FRAMEWORKS/"

echo "==> 准备标准库"
rm -rf "$PYHOME"
mkdir -p "$PYHOME/lib"
cp -R "$FRAMEWORKS/Python.xcframework/lib/python${PY_VER}" "$STDLIB"

# 裁掉运行时用不到的大块（test 一项就占 27 MB）
rm -rf "$STDLIB/test" "$STDLIB/idlelib" "$STDLIB/tkinter" "$STDLIB/turtledemo" \
       "$STDLIB/ensurepip" "$STDLIB/venv" "$STDLIB/lib2to3" "$STDLIB/pydoc_data"
find "$STDLIB" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true

# ★ lib-dynload 必须按「平台」分开，不能只按架构。
#
# CPython 在找扩展模块时匹配的是编译期写死的后缀：
#   真机      → *.cpython-312-iphoneos.so
#   模拟器    → *.cpython-312-iphonesimulator.so
# 只放模拟器那份时，真机上 import math 会报 **No module named 'math'**
# （文件名后缀不匹配，等同于不存在）。这个 bug 曾经真的发到过真机上。
XC="$FRAMEWORKS/Python.xcframework"
DEVICE_DYN="$XC/ios-arm64/lib-arm64/python${PY_VER}/lib-dynload"
if [ ! -d "$DEVICE_DYN" ]; then
  echo "!! 找不到设备切片 $DEVICE_DYN，Python.xcframework 结构异常" >&2
  exit 1
fi

# 1) 真机用：打进 App 的那一份
rm -rf "$STDLIB/lib-dynload"
cp -R "$DEVICE_DYN" "$STDLIB/lib-dynload"

# 2) 模拟器用：单独放到 lib-dynload-sim，由 PyBridge 在模拟器构建时
#    把它加进 PYTHONPATH（见 App/Sources/PyBridge/PyBridge.swift）
case "$(uname -m)" in
  arm64|aarch64) SIM_ARCH="lib-arm64" ;;
  *)             SIM_ARCH="lib-x86_64" ;;
esac
SIM_DYN="$XC/ios-arm64_x86_64-simulator/$SIM_ARCH/python${PY_VER}/lib-dynload"
rm -rf "$STDLIB/lib-dynload-sim"
if [ -d "$SIM_DYN" ]; then
  cp -R "$SIM_DYN" "$STDLIB/lib-dynload-sim"
else
  echo "!! 没有模拟器切片（$SIM_DYN）：模拟器测试可能跑不起来" >&2
fi

# 3) 自检：后缀必须对得上，否则直接失败而不是打个坏包出来
DEV_COUNT=$(ls -1 "$STDLIB/lib-dynload"/*.cpython-*-iphoneos.so 2>/dev/null | wc -l | tr -d ' ')
SIM_COUNT=$(ls -1 "$STDLIB/lib-dynload-sim"/*.cpython-*-iphonesimulator.so 2>/dev/null | wc -l | tr -d ' ')
echo "==> 完成"
du -sh "$FRAMEWORKS/Python.xcframework" "$STDLIB"
echo "    lib-dynload（真机）:     $DEV_COUNT 个 .so"
echo "    lib-dynload-sim（模拟器）: $SIM_COUNT 个 .so"
if [ "$DEV_COUNT" -lt 10 ]; then
  echo "!! 真机 lib-dynload 里的 iphoneos 扩展模块太少（$DEV_COUNT），打包会不可用" >&2
  ls -1 "$STDLIB/lib-dynload" | head -5 >&2
  exit 1
fi
