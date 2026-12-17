#!/usr/bin/env bash
# 服务器一键初始化：非交互创建（或轮换）管理员，并串调 provision-server 预置资产。
# 管理员密码经容器内 loopforge-account 从标准输入读取——不进命令行历史、不落盘；
# 重复运行本脚本会把管理员密码轮换为本次环境变量里的值（幂等语义）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

BASE_URL="http://127.0.0.1:8090"
USER_NAME="devflow-admin"
PROJECT_ID=""
PROJECT_NAME=""
MCP_FILE=""
# 起步 LOOP 默认随发行版导入（create-only：已存在即跳过）；传 --loop-file 覆盖。
LOOP_FILE="$ROOT/assets/loops/team-delivery.loop.json"

usage() {
  echo "用法: bootstrap-server.sh [--base-url URL] [--user NAME] --project ID [--project-name NAME] [--loop-file FILE] [--mcp-file FILE]" >&2
  echo "  密码经环境变量 LOOPFORGE_ADMIN_PASSWORD 传入，不落盘、不回显、无交互。" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --base-url) BASE_URL="$2"; shift 2 ;;
    --user) USER_NAME="$2"; shift 2 ;;
    --project) PROJECT_ID="$2"; shift 2 ;;
    --project-name) PROJECT_NAME="$2"; shift 2 ;;
    --loop-file) LOOP_FILE="$2"; shift 2 ;;
    --mcp-file) MCP_FILE="$2"; shift 2 ;;
    *) usage ;;
  esac
done

if [ -z "$PROJECT_ID" ]; then
  echo "缺少 --project。" >&2
  usage
fi
if [ -z "${LOOPFORGE_ADMIN_PASSWORD:-}" ]; then
  # 未设置时使用文档默认密码（见 docs/server-quickstart.md）。仅限本机/内网试用；
  # 正式环境必须用环境变量覆盖，密码不落盘的原则以环境变量方式继续成立。
  LOOPFORGE_ADMIN_PASSWORD='Devflow-Local-2026!x7'
  echo "未设置 LOOPFORGE_ADMIN_PASSWORD，使用文档默认密码（仅限本机试用；正式环境请用环境变量覆盖）。"
else
  # 写入端透明化：控制台残留的旧环境变量是"轮换成功但登录被拒"的最常见来源，
  # 显式告知本次将以该值为准（只报长度与是否等于文档默认值，不回显内容）。
  if [ "$LOOPFORGE_ADMIN_PASSWORD" = 'Devflow-Local-2026!x7' ]; then
    pw_consistency="与文档默认密码一致"
  else
    pw_consistency="与文档默认密码不一致"
  fi
  echo "已从环境变量读取 LOOPFORGE_ADMIN_PASSWORD（${#LOOPFORGE_ADMIN_PASSWORD} 字符，$pw_consistency），本次把管理员密码轮换为该值。"
fi
# 写入与校验统一使用去除结尾 CR/LF 后的同一值（与 bootstrap-server.ps1 同构）：
# loopforge-account 会对结尾的 LF/CR 各剥一次，环境变量若以回车/换行结尾（控制台
# 复制粘贴常见），不去除会造成"落库值 ≠ 校验值"的自相矛盾失败。
while :; do
  case "$LOOPFORGE_ADMIN_PASSWORD" in
    *$'\r') LOOPFORGE_ADMIN_PASSWORD="${LOOPFORGE_ADMIN_PASSWORD%$'\r'}" ;;
    *$'\n') LOOPFORGE_ADMIN_PASSWORD="${LOOPFORGE_ADMIN_PASSWORD%$'\n'}" ;;
    *) break ;;
  esac
done
if ! printf '%s' "$LOOPFORGE_ADMIN_PASSWORD" | grep -qE '^[!-~]+$'; then
  echo "警告：LOOPFORGE_ADMIN_PASSWORD 含非可见 ASCII 字符；bash 管道按 UTF-8 原样传输，如非有意为之请清除该环境变量后重跑。" >&2
fi
export LOOPFORGE_ADMIN_PASSWORD

# 1/2 等待平台健康。
for _ in $(seq 1 60); do
  if curl -fsS --max-time 3 "$BASE_URL/api/health?ready=1" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
curl -fsS --max-time 3 "$BASE_URL/api/health?ready=1" >/dev/null || {
  echo "平台 $BASE_URL 未就绪（/api/health 60 秒内未通过）。" >&2
  exit 1
}
echo "1/2 平台就绪：$BASE_URL"

# 写入路径：密码走 stdin 管道，不出现在进程参数与命令行历史里。$2 仅用于失败提示定位。
write_admin_password() {
  # 密码写入的唯一实现在 scripts/write-admin-password.sh（bootstrap-server.ps1 也调它）；
  # 待写值经环境变量覆盖传入（nonce 自诊断的临时值也走同一函数），不进参数、不落盘。
  if ! LOOPFORGE_ADMIN_PASSWORD="$1" bash "$ROOT/scripts/write-admin-password.sh" "$ROOT" "$USER_NAME"; then
    echo "loopforge-account 写入管理员密码失败（$2）。" >&2
    return 1
  fi
  return 0
}

# JSON 字符串转义（纯 bash，不依赖 node）：反斜杠、双引号与常见控制字符。
# 其余 <0x20 控制字符会使 JSON 非法，脚本开头的可见 ASCII 检查已对密码告警。
json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

# 登录探测：返回 HTTP 状态码字符串（"200"/"401"/"429"/...，请求层异常为 "ERR"）。
login_status() {
  printf '{"login":"%s","password":"%s"}' "$(json_escape "$USER_NAME")" "$(json_escape "$1")" \
    | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -X POST "$BASE_URL/api/auth/password" \
      -H "Origin: $BASE_URL" -H 'Content-Type: application/json' --data-binary @-
}

if ! write_admin_password "$LOOPFORGE_ADMIN_PASSWORD" "本次轮换"; then
  exit 1
fi
# 写后即验：用同一密码走登录接口自校验，把"轮换成功但密码写坏"变成显式失败。
# 失败时做两级自诊断（与 bootstrap-server.ps1 同构）：
# ① 对比探测：分别用"本次密码"与"文档默认密码"各试一次，区分"值不一致"与"值一致仍被拒"；
# ② nonce 往返：用同一写入路径写一个随机密码再用它登录——200 证明 stdin 写入路径与
#    登录链路都完好，本次 401 属平台状态类瞬时问题，按本次密码重写复验通过即自愈；
#    401 则证明写入路径在当前 shell 环境真的写坏字节，附全部探测结果供定位。
VERIFY_STATUS="$(login_status "$LOOPFORGE_ADMIN_PASSWORD" || echo ERR)"
if [ "$VERIFY_STATUS" != "200" ]; then
  if [ "$VERIFY_STATUS" = "429" ]; then
    echo "管理员密码自校验失败（HTTP 429）：登录尝试限流（每 IP 每分钟 10 次），等一分钟再跑即可。" >&2
    exit 1
  fi
  PROBE_SET="$(login_status "$LOOPFORGE_ADMIN_PASSWORD" || echo ERR)"
  PROBE_DEFAULT="$(login_status 'Devflow-Local-2026!x7' || echo ERR)"
  if [ "$PROBE_SET" = "429" ] || [ "$PROBE_DEFAULT" = "429" ]; then
    echo "自校验失败且对比探测触发登录限流（HTTP 429，每 IP 每分钟 10 次），等一分钟再跑即可。" >&2
    exit 1
  fi
  NONCE="$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 32)"
  PROBE_NONCE="WRITE_FAIL"
  if write_admin_password "$NONCE" "nonce 自诊断"; then
    PROBE_NONCE="$(login_status "$NONCE" || echo ERR)"
  fi
  # 无论诊断走向如何，先把管理员密码恢复为本次目标值，不让平台停留在随机密码状态。
  if ! write_admin_password "$LOOPFORGE_ADMIN_PASSWORD" "诊断后恢复"; then
    echo "严重：自诊断后恢复原密码失败，请立即重跑本脚本重设密码。" >&2
    exit 1
  fi
  if [ "$PROBE_NONCE" = "200" ]; then
    REVERIFY="$(login_status "$LOOPFORGE_ADMIN_PASSWORD" || echo ERR)"
    if [ "$REVERIFY" = "200" ]; then
      echo "警告：自校验曾失败（HTTP $VERIFY_STATUS；本次密码探测 HTTP $PROBE_SET，默认密码探测 HTTP $PROBE_DEFAULT），但 nonce 往返自诊断通过且按本次密码重写后登录 200：判定为平台状态类瞬时问题，已自愈，继续后续预置。" >&2
    else
      echo "管理员密码自校验失败：nonce 往返证明写入路径正常（nonce 登录 HTTP $PROBE_NONCE），但按本次密码重写后登录仍为 HTTP $REVERIFY（本次密码首次探测 HTTP $PROBE_SET，默认密码 HTTP $PROBE_DEFAULT）。请 unset LOOPFORGE_ADMIN_PASSWORD 后重跑。" >&2
      exit 1
    fi
  else
    echo "管理员密码自校验失败且写入路径异常：本次密码探测 HTTP $PROBE_SET，默认密码探测 HTTP $PROBE_DEFAULT，nonce 往返探测 HTTP $PROBE_NONCE——nonce 也登录失败说明同一 stdin 写入路径在当前 shell 环境写坏了字节。请 unset LOOPFORGE_ADMIN_PASSWORD 后重跑；仍失败请在用户自己的终端直接执行本脚本。" >&2
    exit 1
  fi
fi
echo "1/2 管理员已就绪：$USER_NAME"

# 串调预置脚本：起步 LOOP（create-only）、规则（含工作流全局绑定）、服务器技能、可选 MCP。
# MCP 清单默认取 assets/mcp/server-mcps.json（存在才传，清单为空数组时不下发条目）；
# 显式传 --mcp-file 而文件不存在时仍由 provision 报错，不静默跳过。
[ -f "$LOOP_FILE" ] || LOOP_FILE=""
if [ -z "$MCP_FILE" ] && [ -f "$ROOT/assets/mcp/server-mcps.json" ]; then
  MCP_FILE="$ROOT/assets/mcp/server-mcps.json"
fi
exec env LOOPFORGE_ADMIN_PASSWORD="$LOOPFORGE_ADMIN_PASSWORD" \
  bash "$ROOT/scripts/provision-server.sh" \
  --base-url "$BASE_URL" --user "$USER_NAME" \
  --project "$PROJECT_ID" ${PROJECT_NAME:+--project-name "$PROJECT_NAME"} \
  ${LOOP_FILE:+--loop-file "$LOOP_FILE"} \
  ${MCP_FILE:+--mcp-file "$MCP_FILE"}
