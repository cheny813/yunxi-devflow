#!/usr/bin/env bash
# 一键安装固定版本的 codebase-memory-mcp：下载官方安装器后直接执行，无需任何交互。
# 安装到项目内 runtime/cbm；所有版本来自 versions.env。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1090
source "$ROOT/versions.env"

if [ -z "${CBM_VERSION:-}" ]; then
  echo "versions.env 缺少 CBM_VERSION，无法安装。" >&2
  exit 1
fi

TAG="v${CBM_VERSION}"
BASE="https://github.com/DeusData/codebase-memory-mcp/releases/download/${TAG}"

INSTALL_DIR="${ROOT}/runtime/cbm"
DOWNLOAD_DIR="${ROOT}/runtime/cbm/.downloads"
CACHE_DIR="${DOWNLOAD_DIR}/cache"
mkdir -p "$INSTALL_DIR"
mkdir -p "$DOWNLOAD_DIR"
mkdir -p "$CACHE_DIR"
INSTALLER_DIR="$(mktemp -d "${DOWNLOAD_DIR}/cbm-install.XXXXXX")"
INSTALLER="${INSTALLER_DIR}/codebase-memory-mcp-install-${TAG}.sh"
trap 'rm -rf "$INSTALLER_DIR"' EXIT

echo "将安装 codebase-memory-mcp ${CBM_VERSION}（安装器与发布资源都固定到 ${TAG}）。"
echo "安装目录：${INSTALL_DIR}"
echo "下载目录：${INSTALLER_DIR}"
echo "步骤 1/5：准备官方安装器：${INSTALLER}"
if [ -s "$INSTALLER" ]; then
  echo "已存在同版本安装器，直接复用，未重新下载。"
else
  curl -fsSL "https://raw.githubusercontent.com/DeusData/codebase-memory-mcp/${TAG}/install.sh" -o "$INSTALLER"
fi
echo "步骤 2/5：官方安装器已就绪：${INSTALLER}（如需审阅可自行打开该文件）。"
echo "步骤 2/5：赋予安装器执行权限。"
chmod +x "$INSTALLER"

# 发布资源预取到项目内缓存后经本机回环交给安装器：
# 官方安装器用单次下载从 GitHub 拉取约 50MB，跨地域链路上会长时间没有进度、
# 又不能断点续传，表现为"卡在下载"。这里改用 curl 断点续传 + 有限重试把资源落到缓存，
# 再由本机回环 HTTP 提供给安装器；解压、SHA-256 校验与注册仍全部由官方安装器完成。
# 与官方 install.sh 的 detect_os/detect_arch/archive 命名保持一致。
case "$(uname -s)" in
  Darwin) CBS_OS="darwin" ;;
  Linux) CBS_OS="linux" ;;
  MINGW*|MSYS*|CYGWIN*) CBS_OS="windows" ;;
  *) CBS_OS="linux" ;;
esac
case "$(uname -m)" in
  arm64|aarch64) CBS_ARCH="arm64" ;;
  *)
    if [ "$(uname -s)" = "Darwin" ] && sysctl -n machdep.cpu.brand_string 2>/dev/null | grep -qi apple; then
      CBS_ARCH="arm64"
    else
      CBS_ARCH="amd64"
    fi
    ;;
esac
CBS_PORTABLE=""
CBS_EXT="tar.gz"
[ "$CBS_OS" = "windows" ] && CBS_EXT="zip"
[ "$CBS_OS" = "linux" ] && CBS_PORTABLE="-portable"
ARCHIVE="codebase-memory-mcp-${CBS_OS}-${CBS_ARCH}${CBS_PORTABLE}.${CBS_EXT}"

cache_fetch() {
  local url="$1" path="$2" label="$3"
  if [ -s "$path" ]; then
    echo "已缓存 ${label}，跳过下载：${path}"
    return 0
  fi
  echo "下载 ${label}（断点续传、失败自动重试）：${url}"
  curl -fSL --retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 30 \
    -C - -o "${path}.part" "$url"
  mv -f "${path}.part" "$path"
}

echo "步骤 3/5：缓存发布资源到 ${CACHE_DIR}"
cache_fetch "$BASE/checksums.txt" "$CACHE_DIR/checksums.txt" "checksums.txt"
cache_fetch "$BASE/$ARCHIVE" "$CACHE_DIR/$ARCHIVE" "$ARCHIVE"

# 用 Python 标准库起一个只读本机回环服务，仅暴露缓存目录。
# Python 不可用时退回直连 BASE：仍能安装，只是重新走安装器自带的单次下载路径。
DOWNLOAD_URL="$BASE"
SERVER_PID=""
if command -v python3 >/dev/null 2>&1 || command -v python >/dev/null 2>&1; then
  PY="$(command -v python3 2>/dev/null || command -v python)"
  PORT="$(PY="$PY" "$PY" - <<'PY'
import socket
s = socket.socket()
s.bind(('127.0.0.1', 0))
print(s.getsockname()[1])
s.close()
PY
)"
  SERVER_LOG="${INSTALLER_DIR}/loopback.log"
  (
    cd "$CACHE_DIR"
    exec "$PY" -m http.server "$PORT" --bind 127.0.0.1 >"$SERVER_LOG" 2>&1
  ) &
  SERVER_PID=$!
  # 等服务就绪。
  for _ in $(seq 1 40); do
    if curl -fsS --noproxy '*' -o /dev/null "http://127.0.0.1:${PORT}/checksums.txt" 2>/dev/null; then
      break
    fi
    sleep 0.15
  done
  DOWNLOAD_URL="http://127.0.0.1:${PORT}"
  echo "步骤 4/5：本机回环文件服务已就绪（端口 ${PORT}）。"
else
  echo "步骤 4/5：未找到 Python，回退到官方直连下载（可能较慢）。"
fi

cleanup_server() {
  if [ -n "$SERVER_PID" ]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
}
trap 'cleanup_server; rm -rf "$INSTALLER_DIR"' EXIT

echo "步骤 5/5：停掉可能持有旧构建世代锁的 CBM 进程（不清场则新二进制会被 exact-build admission 拒绝接入）。"
bash "$ROOT/scripts/cbm-stop.sh"

echo "步骤 5/5：运行官方安装器；它会自动校验 SHA-256 并注册 MCP。"
CBM_DOWNLOAD_URL="$DOWNLOAD_URL" bash "$INSTALLER" "--dir=$INSTALL_DIR"

echo "安装完成。请打开新终端运行：codebase-memory-mcp --version"
echo "输出应对应 ${CBM_VERSION}；随后重启 IDE/Agent 并确认 MCP 列表出现 codebase-memory-mcp。"
