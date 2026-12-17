#!/usr/bin/env bash
# 为本发行版生成本地 .env。幂等：保留已有值，重复执行不会轮换凭据。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/.env"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --output)
      [ "$#" -ge 2 ] || { echo "--output 需要一个路径" >&2; exit 2; }
      OUT="$2"; shift 2 ;;
    -h|--help)
      echo "用法：configure.sh [--output <路径>]"; exit 0 ;;
    *)
      echo "未知参数：$1" >&2; exit 2 ;;
  esac
done

if ! command -v openssl >/dev/null 2>&1; then
  echo "生成密钥需要 openssl。" >&2
  exit 1
fi

new_secret() { openssl rand -hex 32; }

new_credential_key() {
  printf 'dev:%s' "$(openssl rand -base64 32 | tr -d '\n')"
}

ensure_credential_keys() {
  local key='AGENTFLOW_CREDENTIAL_KEYS' value
  value="$(existing "$key")"
  if [[ ! "$value" =~ ^[A-Za-z0-9_-]{1,32}:[A-Za-z0-9+/]+={0,2}$ ]]; then
    value="$(new_credential_key)"
  fi
  printf '%s=%s\n' "$key" "$value"
}

# 从 OUT 中读取 KEY 的已有值，不 source 任意代码。
existing() {
  [ -f "$OUT" ] || return 0
  sed -n "s/^$1=//p" "$OUT" | head -n 1
}

ensure() {
  local key="$1" value
  value="$(existing "$key")"
  if [ -z "$value" ]; then
    value="$(new_secret)"
  fi
  printf '%s=%s\n' "$key" "$value"
}

DATA_DIR="$(existing LOOPFORGE_DATA_DIR)"
if [ -z "$DATA_DIR" ]; then
  DATA_DIR="$ROOT/runtime/loopforge-data"
fi

TMP="$(mktemp)"
{
  echo "# 由 scripts/configure.sh 生成。请妥善保管本文件（已被 git 忽略）。"
  echo "COMPOSE_PROJECT_NAME=yunxi-devflow"
  echo "LOOPFORGE_DATA_DIR=$DATA_DIR"
  # Windows 宿主无法把数据目录挂回同名容器内路径（compose 挂载目标必须是 POSIX
  # 路径），显式固定为 /workspace；此时 LoopForge 的 docker 沙箱不可用。
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) echo "LOOPFORGE_DATA_DIR_IN_CONTAINER=/workspace" ;;
  esac
  echo "LOOPFORGE_BIND=\${LOOPFORGE_BIND:-127.0.0.1}"
  echo "AGENTFLOW_HTTP_PORT=\${AGENTFLOW_HTTP_PORT:-8090}"
  echo "AGENTFLOW_ALLOW_SIGNUP=false"
  ensure LOOPFORGE_DB_PASSWORD
  ensure LOOPFORGE_DB_ROOT_PASSWORD
  ensure AGENTFLOW_SESSION_SECRET
  ensure_credential_keys
} > "$TMP"

mv "$TMP" "$OUT"
chmod 600 "$OUT" 2>/dev/null || true
echo "已写入 $OUT（密钥在本地生成，未打印）。"
