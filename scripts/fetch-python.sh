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

# lib-dynload 按架构分目录，按当前机器选（CI 的模拟器架构跟随 runner）
case "$(uname -m)" in
  arm64|aarch64) SLICE_ARCH="lib-arm64" ;;
  *)             SLICE_ARCH="lib-x86_64" ;;
esac
SLICE="ios-arm64_x86_64-simulator"
if [ ! -d "$FRAMEWORKS/Python.xcframework/$SLICE/$SLICE_ARCH/python${PY_VER}/lib-dynload" ]; then
  SLICE_ARCH="lib-arm64"
fi
rm -rf "$STDLIB/lib-dynload"
cp -R "$FRAMEWORKS/Python.xcframework/$SLICE/$SLICE_ARCH/python${PY_VER}/lib-dynload" "$STDLIB/lib-dynload"

echo "==> 完成"
du -sh "$FRAMEWORKS/Python.xcframework" "$STDLIB"
echo "    lib-dynload: $(ls -1 "$STDLIB/lib-dynload" | wc -l) 个模块"
