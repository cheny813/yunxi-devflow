#!/usr/bin/env bash
# 统一脚本入口：子命令直达，或不带参数进入交互菜单选择底层脚本。
# 子命令模式：devflow.sh <子命令> [透传参数...]——无交互，适合脚本/CI 串调。
# 菜单模式：devflow.sh——列菜单选数字，执行后回到菜单，0/EOF 退出；
# 菜单项执行失败不退出菜单（打印退出码继续），便于连续操作。
# 入口只做分发：不改参数、不吞输出、不重复实现任何行为；行为契约见 docs/scripts.md。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$ROOT/scripts"

usage() {
  echo "用法: devflow.sh <子命令> [透传参数...]" >&2
  echo "子命令: init teardown doctor configure check-versions install-dev install-cbm cbm-stop bootstrap-server provision-server（不带子命令则进入交互菜单）" >&2
  echo "  init     = 一键初始化：版本校验 → 环境自检 → 生成 .env → 启动平台 → 管理员与预置资产" >&2
  echo "  teardown = 一键删除：移除平台容器；--purge-data 连数据卷一起删（破坏性）" >&2
  exit 1
}

# 一键删除：teardown 移除平台容器与网络，数据卷与 .env 保留（重跑 init 即恢复）；
# --purge-data 额外删除 Docker 命名卷（mysql 数据库、平台数据，破坏性）。宿主侧
# 两处数据（.env 密钥、LOOPFORGE_DATA_DIR 数据目录）不自动删除，只打印路径提示。
# purge 属破坏性操作：调用方须先取得用户显式确认（菜单模式内置确认）。
teardown_all() {
  local purge="$1"
  if [ ! -f "$ROOT/.env" ]; then
    echo "未发现 .env（可能尚未部署过）。如需清理残留容器，请手动执行：docker compose --profile platform down" >&2
    return 1
  fi
  if [ "$purge" = "purge" ]; then
    echo "=== 一键删除（含数据）：移除容器与全部数据卷 ==="
    (cd "$ROOT" && docker compose --profile platform down -v) || { echo "docker compose down 失败。"; return 1; }
    echo "已移除容器与数据卷。宿主侧两处数据未自动删除，如需彻底清理请手动处理："
    echo "  - $ROOT/.env（密钥文件）"
    echo "  - .env 里 LOOPFORGE_DATA_DIR 指向的数据目录（工作区/会话文件）"
  else
    echo "=== 一键删除：停止并移除容器（数据卷与 .env 保留，重跑 init 即恢复）==="
    (cd "$ROOT" && docker compose --profile platform down) || { echo "docker compose down 失败。"; return 1; }
  fi
}

# 一键初始化：按依赖顺序串起首次部署全流程；任何一步失败立即中止并指出卡在哪步。
# 子命令模式可透传 bootstrap-server 参数（如 --project devflow-team）；
# 无参数时交互询问项目 ID（回车取默认 devflow-team）。
init_all() {
  echo "=== 一键初始化 1/5：版本钉扎校验 ==="
  bash "$SCRIPTS/check-versions.sh" || { echo "check-versions 失败，中止（对照 versions.env 与 compose.yaml）。"; return 1; }
  echo "=== 一键初始化 2/5：环境自检 ==="
  bash "$SCRIPTS/doctor.sh" || { echo "doctor 失败，中止（按 doctor 输出补齐依赖）。"; return 1; }
  echo "=== 一键初始化 3/5：生成 .env ==="
  bash "$SCRIPTS/configure.sh" || { echo "configure 失败，中止。"; return 1; }
  echo "=== 一键初始化 4/5：启动平台（拉取镜像可能耗时数分钟）==="
  (cd "$ROOT" && docker compose --profile platform up -d) || { echo "docker compose up 失败，中止。"; return 1; }
  echo "=== 一键初始化 5/5：管理员与预置资产（等平台健康后执行）==="
  if [ $# -gt 0 ]; then
    bash "$SCRIPTS/bootstrap-server.sh" "$@"
  else
    local project=""
    read -r -p "项目 ID [devflow-team]: " project || return 1
    bash "$SCRIPTS/bootstrap-server.sh" --project "${project:-devflow-team}"
  fi
}

dispatch() {
  local cmd="$1"; shift
  case "$cmd" in
    doctor|configure|check-versions|install-dev|install-cbm|cbm-stop|bootstrap-server|provision-server)
      bash "$SCRIPTS/$cmd.sh" "$@" ;;
    init) init_all "$@" ;;
    teardown)
      local purge=""
      if [ "${1:-}" = "--purge-data" ]; then purge="purge"; fi
      teardown_all "$purge" ;;
    help|-h|--help) usage ;;
    *) echo "未知子命令：$cmd" >&2; usage ;;
  esac
}

menu() {
  while true; do
    cat <<'MENU'

yunxi-devflow 脚本入口
  1) doctor             环境自检（依赖与版本漂移）
  2) configure          生成 .env（首次部署/轮换密钥）
  3) check-versions     版本钉扎校验
  4) install-dev        本机安装 chrome-devtools MCP + 官方技能
  5) install-cbm        安装固定版本 CBM
  6) cbm-stop           停止 CBM 进程并重置世代锁
  7) bootstrap-server   服务器一键初始化（管理员 + 预置资产）
  8) provision-server   预置 LOOP/规则/技能/MCP 到平台
  9) 一键初始化          从零到平台可用：版本校验 → 自检 → .env → 起平台 → 账号与资产
  10) 一键删除           移除平台容器；可选连数据卷一起删（破坏性，二次确认）
  0) 退出
MENU
    local sel=""
    read -r -p "选择: " sel || exit 0
    case "$sel" in
      0) exit 0 ;;
      1|2|3|4|5|6|7|8)
        local name
        case "$sel" in
          1) name=doctor ;;
          2) name=configure ;;
          3) name=check-versions ;;
          4) name=install-dev ;;
          5) name=install-cbm ;;
          6) name=cbm-stop ;;
          7) name=bootstrap-server ;;
          8) name=provision-server ;;
        esac
        if ! bash "$SCRIPTS/$name.sh"; then
          echo "（$name 退出码非 0，回到菜单。）"
        fi ;;
      9) init_all ;;
      10)
        local dsel=""
        read -r -p "删除级别 a) 仅移除容器（数据保留，可恢复） b) 连数据卷一起删（破坏性） [a/b]: " dsel || exit 0
        case "$dsel" in
          a) teardown_all "" ;;
          b)
            local conf=""
            read -r -p "将删除全部平台数据（数据库/凭据/平台元数据），输入 yes 确认: " conf || exit 0
            if [ "$conf" = "yes" ]; then teardown_all purge; else echo "已取消。"; fi ;;
          *) echo "无效选择：$dsel" ;;
        esac ;;
      "") ;;
      *) echo "无效选择：$sel" ;;
    esac
  done
}

if [ $# -eq 0 ]; then
  menu
else
  dispatch "$@"
fi
