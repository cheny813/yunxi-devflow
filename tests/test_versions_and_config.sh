#!/usr/bin/env bash
# 薄发行版契约测试：固定版本与 compose 一致，configure.sh 生成完整、
# 幂等且不泄露密钥的 .env。
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0
PASS=0

check() {
  local name="$1" ok="$2"
  if [ "$ok" = "1" ]; then
    echo "通过：$name"; PASS=$((PASS+1))
  else
    echo "失败：$name"; FAIL=$((FAIL+1))
  fi
}

# --- versions.env 是单一真相源 ---
check "versions.env 存在" "$([ -f "$ROOT/versions.env" ] && echo 1 || echo 0)"
if [ -f "$ROOT/versions.env" ]; then
  # shellcheck disable=SC1090
  source "$ROOT/versions.env"
  check "LOOPFORGE_VERSION 固定为 0.4.5" "$([ "${LOOPFORGE_VERSION:-}" = "0.4.5" ] && echo 1 || echo 0)"
  check "CBM_VERSION 固定为 0.13.0" "$([ "${CBM_VERSION:-}" = "0.13.0" ] && echo 1 || echo 0)"
  check "CHROME_DEVTOOLS_MCP_VERSION 固定为 1.16.0" "$([ "${CHROME_DEVTOOLS_MCP_VERSION:-}" = "1.16.0" ] && echo 1 || echo 0)"
  check "MYSQL_VERSION 固定为 8.4" "$([ "${MYSQL_VERSION:-}" = "8.4" ] && echo 1 || echo 0)"
fi

# --- compose.yaml 引用固定版本，无 :latest、无本地构建 ---
if [ -f "$ROOT/compose.yaml" ]; then
  grep -q 'ghcr.io/tencent/loopforge:0.4.5' "$ROOT/compose.yaml"
  check "compose 固定 loopforge 0.4.5 镜像" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -q 'mysql:8.4' "$ROOT/compose.yaml"
  check "compose 固定 mysql 8.4 镜像" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qE 'image:.*:latest|:[0-9]+\.[0-9]+\.\*' "$ROOT/compose.yaml"; then
    check "compose 无浮动 tag" 0
  else
    check "compose 无浮动 tag" 1
  fi
  if grep -qE '^\s*build:' "$ROOT/compose.yaml"; then
    check "compose 不做本地构建" 0
  else
    check "compose 不做本地构建" 1
  fi
  if grep -qF '${LOOPFORGE_DATA_DIR}:${LOOPFORGE_DATA_DIR_IN_CONTAINER:-${LOOPFORGE_DATA_DIR}}' "$ROOT/compose.yaml" \
     && grep -qF '"-workspaces", "${LOOPFORGE_DATA_DIR_IN_CONTAINER:-${LOOPFORGE_DATA_DIR}}/workspaces"' "$ROOT/compose.yaml"; then
    check "compose 数据目录容器内路径与宿主同路径（docker 沙箱可解析）" 1
  else
    check "compose 数据目录容器内路径与宿主同路径（docker 沙箱可解析）" 0
  fi
else
  check "compose.yaml 存在" 0
fi

# --- configure.sh 生成完整、幂等、不泄露密钥的 .env ---
if [ -f "$ROOT/scripts/configure.sh" ]; then
  # 使用仓库内已忽略的 tmp/，避免 Windows 盘符路径触发安全删除守卫。
  TMP_ROOT="$ROOT/tmp"
  mkdir -p "$TMP_ROOT"
  TMP_DIR="$(mktemp -d "$TMP_ROOT/configure.XXXXXX")"
  OUT="$TMP_DIR/.env"
  bash "$ROOT/scripts/configure.sh" --output "$OUT" >/dev/null 2>&1
  check "configure.sh 创建 .env" "$([ -f "$OUT" ] && echo 1 || echo 0)"
  if [ -f "$OUT" ]; then
    for key in LOOPFORGE_DB_PASSWORD LOOPFORGE_DB_ROOT_PASSWORD AGENTFLOW_SESSION_SECRET AGENTFLOW_CREDENTIAL_KEYS; do
      grep -q "^${key}=.\{16,\}" "$OUT"
      check "configure.sh 设置强密钥 $key" "$([ $? -eq 0 ] && echo 1 || echo 0)"
    done
    grep -qE '^AGENTFLOW_CREDENTIAL_KEYS=[A-Za-z0-9_-]{1,32}:[A-Za-z0-9+/]+={0,2}$' "$OUT"
    check "configure.sh 生成 kid:base64 凭据密钥" "$([ $? -eq 0 ] && echo 1 || echo 0)"
    # Windows 宿主（Git Bash）须显式固定容器内数据目录为 /workspace（无法同路径挂载）
    case "$(uname -s)" in
      MINGW*|MSYS*|CYGWIN*)
        grep -q '^LOOPFORGE_DATA_DIR_IN_CONTAINER=/workspace$' "$OUT"
        check "configure.sh 固定容器内数据目录（Windows）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
        ;;
    esac
    # 幂等性：第二次执行不得轮换已有密钥
    BEFORE="$(grep '^AGENTFLOW_SESSION_SECRET=' "$OUT")"
    KEYS_BEFORE="$(grep '^AGENTFLOW_CREDENTIAL_KEYS=' "$OUT")"
    bash "$ROOT/scripts/configure.sh" --output "$OUT" >/dev/null 2>&1
    AFTER="$(grep '^AGENTFLOW_SESSION_SECRET=' "$OUT")"
    KEYS_AFTER="$(grep '^AGENTFLOW_CREDENTIAL_KEYS=' "$OUT")"
    check "configure.sh 幂等（不轮换密钥）" "$([ "$BEFORE" = "$AFTER" ] && echo 1 || echo 0)"
    check "configure.sh 幂等（不轮换凭据密钥）" "$([ "$KEYS_BEFORE" = "$KEYS_AFTER" ] && echo 1 || echo 0)"
    # 密钥不得写入标准输出
    STDOUT="$(bash "$ROOT/scripts/configure.sh" --output "$TMP_DIR/.env2" 2>/dev/null)"
    case "$STDOUT" in
      *"$AFTER"*) check "configure.sh 绝不回显密钥" 0 ;;
      *) check "configure.sh 绝不回显密钥" 1 ;;
    esac
  fi
  rm -rf "$TMP_DIR"
else
  check "configure.sh 存在" 0
fi

echo "----"
echo "通过=$PASS 失败=$FAIL"
[ "$FAIL" -eq 0 ]
