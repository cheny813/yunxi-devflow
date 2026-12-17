#!/usr/bin/env bash
# 运维主机的前置检查。--list 只打印检查项名称。
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECKS="docker compose openssl pinned-versions docker-socket"

if [ "${1:-}" = "--list" ]; then
  echo "$CHECKS"
  exit 0
fi

FAIL=0
# 只有 MISS 会阻断前置检查；WARN 仅作提示（例如 Windows 上的 Docker Desktop
# 使用命名管道，而非 /var/run/docker.sock）。
report() { echo "[$1] $2"; [ "$1" = "MISS" ] && FAIL=$((FAIL+1)); return 0; }

command -v docker >/dev/null 2>&1 && report OK "docker 已安装" || report MISS "未找到 docker"
if docker compose version >/dev/null 2>&1; then report OK "docker compose 可用";
else report MISS "docker compose 不可用"; fi
command -v openssl >/dev/null 2>&1 && report OK "openssl 已安装" || report MISS "未找到 openssl"

# shellcheck disable=SC1090
source "$ROOT/versions.env"
if grep -q "loopforge:${LOOPFORGE_VERSION}" "$ROOT/compose.yaml" &&
   grep -q "mysql:${MYSQL_VERSION}" "$ROOT/compose.yaml"; then
  report OK "固定版本与 compose.yaml 一致"
else
  report MISS "固定版本与 compose.yaml 不一致（已漂移）"
fi

if [ -S /var/run/docker.sock ]; then report OK "docker socket 存在";
else report WARN "docker socket 不在 /var/run/docker.sock（请设置 LOOPFORGE_DOCKER_SOCKET）"; fi

echo "----"
if [ "$FAIL" -eq 0 ]; then echo "doctor: 通过"; exit 0; else echo "doctor: $FAIL 项缺失"; exit 1; fi
