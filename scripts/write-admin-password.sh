#!/usr/bin/env bash
# 管理员密码写入的唯一实现：把环境变量 LOOPFORGE_ADMIN_PASSWORD 经 stdin 管道喂给
# 容器内 loopforge-account（等价于把账号密码对齐到该环境变量值）。
# 用法: write-admin-password.sh <project-root> <user>
# 密码只从环境变量读取：不进命令行参数、不落盘、不回显。
# 以脚本文件而非 `bash -c` 字符串被调用：PowerShell 5.1 传含双引号的原生参数会剥掉
# 引号，脚本字符串会被损坏；脚本文件路径不经参数封送，无此问题。
set -euo pipefail

ROOT="${1:?缺少项目根目录参数}"
USER_NAME="${2:?缺少用户名参数}"
if [ -z "${LOOPFORGE_ADMIN_PASSWORD:-}" ]; then
  echo "LOOPFORGE_ADMIN_PASSWORD 未设置。" >&2
  exit 1
fi

# MSYS_NO_PATHCONV=1 仅在 Git Bash 有意义：阻止它把容器内路径 /app/... 改写为宿主路径。
printf '%s\n' "$LOOPFORGE_ADMIN_PASSWORD" \
  | (cd "$ROOT" && MSYS_NO_PATHCONV=1 docker compose --profile platform exec -T platform /app/bin/loopforge-account -user "$USER_NAME" -admin >/dev/null)
