#!/usr/bin/env bash
# 停掉本机所有 codebase-memory-mcp 进程，并重置机器级协调状态（世代锁）。
#
# 背景：CBM 的 `daemon stop` 在有活跃客户端时拒绝执行，只能杀进程；exe 更新后
# 旧 daemon 若仍持有旧构建哈希的世代锁，新二进制会被 exact-build admission
# 拒绝接入，症状是新启动秒失败并报 "CBM daemon could not start within
# 30000 ms"（并非真的等了 30 秒）。更新/重装 CBM 前，以及出现该症状时，
# 运行本脚本清场，再从既定工作区根目录重新拉起即可。
#
# 用法: cbm-stop.sh [--keep-locks]
#   --keep-locks  只停进程，不清理锁目录（默认清理：进程清空后残留的世代锁
#                 会让后续启动被判入"未验证世代"；锁目录由 CBM 启动时重建）。
set -uo pipefail

KEEP_LOCKS=0
[ "${1:-}" = "--keep-locks" ] && KEEP_LOCKS=1

if command -v taskkill >/dev/null 2>&1; then
  # Windows（Git Bash）：双斜杠避免路径改写；进程不存在时的非零退出属预期。
  taskkill //IM codebase-memory-mcp.exe //F >/dev/null 2>&1 || true
else
  pkill -f codebase-memory-mcp 2>/dev/null || true
fi

if [ "$KEEP_LOCKS" -eq 0 ] && [ -n "${LOCALAPPDATA:-}" ]; then
  for d in "$LOCALAPPDATA"/cbm-daemon-*; do
    [ -d "$d" ] || continue
    if command -v cygpath >/dev/null 2>&1; then
      rm -rf "$(cygpath -u "$d")" 2>/dev/null || rm -rf "$d" 2>/dev/null || true
    else
      rm -rf "$d" 2>/dev/null || true
    fi
  done
  echo "已停止 codebase-memory-mcp 进程，并重置机器级锁目录（$LOCALAPPDATA/cbm-daemon-*）。"
else
  echo "已停止 codebase-memory-mcp 进程（锁目录未动）。"
fi
echo "重新使用 CBM 时，请从既定工作区根目录启动（CBM 客户端接入按工作目录协调）。"
