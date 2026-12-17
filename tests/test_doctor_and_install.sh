#!/usr/bin/env bash
# 运维脚本的契约测试：doctor 列出其检查项，install-dev 不下载未固定版本的 CBM。
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0; PASS=0
check() {
  if [ "$2" = "1" ]; then echo "通过：$1"; PASS=$((PASS+1));
  else echo "失败：$1"; FAIL=$((FAIL+1)); fi
}

if [ -f "$ROOT/scripts/doctor.sh" ]; then
  LIST="$(bash "$ROOT/scripts/doctor.sh" --list 2>/dev/null)"
  for item in docker compose openssl pinned-versions docker-socket; do
    case "$LIST" in
      *"$item"*) check "doctor 列出检查项：$item" 1 ;;
      *) check "doctor 列出检查项：$item" 0 ;;
    esac
  done
else
  check "doctor.sh 存在" 0
fi

if [ -f "$ROOT/scripts/install-dev.sh" ]; then
  # 必须引用 versions.env 中固定的 CBM 版本，绝不能用 latest。
  # shellcheck disable=SC1090
  source "$ROOT/versions.env"
  grep -q "CBM_VERSION" "$ROOT/scripts/install-dev.sh"
  check "install-dev 使用 versions.env 的 CBM_VERSION" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -q "\${CBM_VERSION" "$ROOT/scripts/install-dev.sh"
  check "install-dev 插值固定 CBM 版本" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qE 'cbm.*latest|install.sh.*\|.*bash' "$ROOT/scripts/install-dev.sh"; then
    check "install-dev 固定版本且不管道执行远程脚本" 0
  else
    check "install-dev 固定版本且不管道执行远程脚本" 1
  fi

  grep -qF 'CHROME_DEVTOOLS_MCP_VERSION' "$ROOT/scripts/install-dev.sh"
  check "install-dev 读取 versions.env 的 CDP 固定版本" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF "mcpServers['chrome-devtools']" "$ROOT/scripts/install-dev.sh"
  check "install-dev 注册 chrome-devtools MCP" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF -- '-y' "$ROOT/scripts/install-dev.sh"
  check "install-dev 用 -y 消除 npx 交互" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'assets/vendor/chrome-devtools-mcp' "$ROOT/scripts/install-dev.sh"
  check "install-dev 安装随仓库分发的 chrome-devtools 官方技能" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qi 'latest' "$ROOT/scripts/install-dev.sh"; then
    check "install-dev 不含 latest" 0
  else
    check "install-dev 不含 latest" 1
  fi
  if grep -qE 'read -r -p|read -p' "$ROOT/scripts/install-dev.sh"; then
    check "install-dev 无 read 交互" 0
  else
    check "install-dev 无 read 交互" 1
  fi
  # 行为断言跟随 versions.env：只有 test_versions_and_config 固定 pin 值用于漂移检测。
  EXPECTED_ENTRY="chrome-devtools-mcp@${CHROME_DEVTOOLS_MCP_VERSION}"
  CDP_SKILL_NAMES='a11y-debugging chrome-devtools chrome-devtools-cli cookie-debugging debug-optimize-lcp inspect-in-devtools memory-leak-debugging troubleshooting'

  # 真实执行：把 MCP 配置与技能目录指向临时位置，验证合并注册与技能复制，
  # 不触碰开发者真实的 ~/.codebuddy/mcp.json。
  TMP_ROOT="$ROOT/tmp/cdp-install-sh"
  rm -rf "$TMP_ROOT"
  mkdir -p "$TMP_ROOT"
  printf '%s' '{"mcpServers":{"existing":{"command":"fake","args":[]}}}' > "$TMP_ROOT/mcp.json"
  OLD_MCP="${CODEBUDDY_MCP_CONFIG-}"
  OLD_SKILLS="${CODEBUDDY_SKILLS_DIR-}"
  export CODEBUDDY_MCP_CONFIG="$TMP_ROOT/mcp.json"
  export CODEBUDDY_SKILLS_DIR="$TMP_ROOT/skills"
  bash "$ROOT/scripts/install-dev.sh" >/dev/null 2>&1
  node -e 'const fs=require("fs");const c=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));const e=c.mcpServers["chrome-devtools"];process.exit(c.mcpServers.existing&&e&&e.args.includes(process.argv[2])&&e.disabled===false?0:1)' "$TMP_ROOT/mcp.json" "$EXPECTED_ENTRY"
  check "install-dev 合并注册固定版本 chrome-devtools 并保留已有条目" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  [ -f "$TMP_ROOT/skills/chrome-devtools/SKILL.md" ]
  check "install-dev 复制 chrome-devtools 官方技能" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  [ -f "$TMP_ROOT/skills/a11y-debugging/SKILL.md" ]
  check "install-dev 复制 a11y-debugging 官方技能" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  MISSING=0
  for n in $CDP_SKILL_NAMES; do [ -f "$TMP_ROOT/skills/$n/SKILL.md" ] || MISSING=$((MISSING+1)); done
  check "install-dev 安装全部 8 个官方技能" "$([ "$MISSING" -eq 0 ] && echo 1 || echo 0)"
  [ -f "$TMP_ROOT/skills/codebase-memory-team/SKILL.md" ]
  check "install-dev 仍复制团队代码图谱技能" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  # 对已有完整配置重复运行：内容应字节稳定，不产生重复条目。
  cp "$TMP_ROOT/mcp.json" "$TMP_ROOT/mcp.first.json"
  bash "$ROOT/scripts/install-dev.sh" >/dev/null 2>&1
  cmp -s "$TMP_ROOT/mcp.first.json" "$TMP_ROOT/mcp.json"
  check "install-dev 对已有配置重复运行幂等" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  # 边界：IDE 首次创建的 mcp.json 可能是空文件。
  : > "$TMP_ROOT/mcp.json"
  bash "$ROOT/scripts/install-dev.sh" >/dev/null 2>&1
  grep -qF "$EXPECTED_ENTRY" "$TMP_ROOT/mcp.json"
  check "install-dev 处理空 mcp.json" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if [ -z "$OLD_MCP" ]; then unset CODEBUDDY_MCP_CONFIG; else export CODEBUDDY_MCP_CONFIG="$OLD_MCP"; fi
  if [ -z "$OLD_SKILLS" ]; then unset CODEBUDDY_SKILLS_DIR; else export CODEBUDDY_SKILLS_DIR="$OLD_SKILLS"; fi
  rm -rf "$TMP_ROOT"
else
  check "install-dev.sh 存在" 0
fi

if [ -f "$ROOT/scripts/install-cbm.sh" ]; then
  ONE_CBM="$ROOT/scripts/install-cbm.sh"
  grep -q 'CBM_VERSION' "$ONE_CBM"
  check "install-cbm 使用 versions.env 的 CBM_VERSION" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'v${CBM_VERSION}' "$ONE_CBM"
  check "install-cbm 使用 v 前缀固定 tag" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qF 'releases/download/${TAG}' "$ONE_CBM" && grep -qF 'CBM_DOWNLOAD_URL="$DOWNLOAD_URL" bash "$INSTALLER"' "$ONE_CBM"; then
    check "install-cbm 把发布资源固定到 tag 并传给子进程" 1
  else
    check "install-cbm 把发布资源固定到 tag 并传给子进程" 0
  fi
  if grep -qF 'curl -fSL --retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 30' "$ONE_CBM" && grep -qF -- '-C -' "$ONE_CBM"; then
    check "install-cbm 用 curl 断点续传缓存发布资源" 1
  else
    check "install-cbm 用 curl 断点续传缓存发布资源" 0
  fi
  if grep -qF 'http.server' "$ONE_CBM" && grep -qF 'DOWNLOAD_URL="http://127.0.0.1:${PORT}"' "$ONE_CBM"; then
    check "install-cbm 经本机回环提供缓存资源" 1
  else
    check "install-cbm 经本机回环提供缓存资源" 0
  fi
  grep -qF 'CACHE_DIR="${DOWNLOAD_DIR}/cache"' "$ONE_CBM"
  check "install-cbm 发布资源落到项目缓存目录" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'cleanup_server' "$ONE_CBM"
  check "install-cbm 结束时关闭回环服务" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qi 'latest' "$ONE_CBM"; then
    check "install-cbm 不含 latest" 0
  else
    check "install-cbm 不含 latest" 1
  fi
  grep -q 'curl.*-o' "$ONE_CBM"
  check "install-cbm 下载安装器到文件" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'if [ -s "$INSTALLER" ]' "$ONE_CBM"
  check "install-cbm 复用已下载的安装器" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -q 'mktemp' "$ONE_CBM"
  check "install-cbm 使用唯一临时安装器路径" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qF 'read -r -p' "$ONE_CBM"; then
    check "install-cbm 无任何 read 交互（一键运行）" 0
  else
    check "install-cbm 无任何 read 交互（一键运行）" 1
  fi
  grep -q 'chmod +x' "$ONE_CBM"
  check "install-cbm 赋予安装器执行权限" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'codebase-memory-mcp --version' "$ONE_CBM"
  check "install-cbm 提示版本验证" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qE 'curl.*\|.*bash|bash <\(' "$ONE_CBM"; then
    check "install-cbm 不管道执行远程脚本" 0
  else
    check "install-cbm 不管道执行远程脚本" 1
  fi
  if grep -qE 'less|read -r' "$ONE_CBM"; then
    check "install-cbm 不分页审阅、下载后直接执行" 0
  else
    check "install-cbm 不分页审阅、下载后直接执行" 1
  fi
  if grep -qE 'read -r -p "安装目录|read -r -p "下载目录' "$ONE_CBM"; then
    check "install-cbm 不询问目录（直接用默认）" 0
  else
    check "install-cbm 不询问目录（直接用默认）" 1
  fi
  grep -qF '"--dir=$INSTALL_DIR"' "$ONE_CBM"
  check "install-cbm 把项目内默认安装目录传给上游安装器" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'mkdir -p "$DOWNLOAD_DIR"' "$ONE_CBM"
  check "install-cbm 自动创建下载目录" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'INSTALL_DIR="${ROOT}/runtime/cbm"' "$ONE_CBM"
  check "install-cbm 默认安装目录在项目 runtime/cbm" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'runtime/cbm/.downloads' "$ONE_CBM"
  check "install-cbm 默认下载目录在项目内" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'cbm-stop.sh' "$ONE_CBM"
  check "install-cbm 替换二进制前先清场 CBM 进程与世代锁" "$([ $? -eq 0 ] && echo 1 || echo 0)"
else
  check "install-cbm.sh 存在" 0
fi

# --- cbm-stop：停 CBM 进程并重置机器级世代锁（daemon stop 被活跃客户端拒绝时的清场路径）---
STOP="$ROOT/scripts/cbm-stop.sh"
if [ -f "$STOP" ]; then
  grep -qF 'codebase-memory-mcp' "$STOP"
  check "cbm-stop 停止 codebase-memory-mcp 进程" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'cbm-daemon-' "$STOP"
  check "cbm-stop 重置机器级锁目录" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF -- '--keep-locks' "$STOP"
  check "cbm-stop 支持 --keep-locks 只停进程" "$([ $? -eq 0 ] && echo 1 || echo 0)"
else
  check "cbm-stop.sh 存在" 0
fi

# --- provision-server：把团队规则（可选 MCP）幂等预置进平台 ---
PROV="$ROOT/scripts/provision-server.sh"
if [ -f "$PROV" ]; then
  grep -qF 'LOOPFORGE_ADMIN_PASSWORD' "$PROV"
  check "provision-server 密码只从环境变量读取" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qE 'read -r -p|read -p' "$PROV"; then
    check "provision-server 无交互提示" 0
  else
    check "provision-server 无交互提示" 1
  fi
  grep -qF '/api/auth/password' "$PROV"
  check "provision-server 用登录接口获取会话" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'Origin:' "$PROV"
  check "provision-server 登录携带同源 Origin 头" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '/api/rules' "$PROV"
  check "provision-server 预置团队规则到平台" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '/api/mcp-servers' "$PROV"
  check "provision-server 支持可选下发 MCP 配置" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '/api/health' "$PROV"
  check "provision-server 先等待平台健康" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qE '\-X PUT|"PUT"' "$PROV"; then
    check "provision-server 幂等（PUT 覆盖同 ID）" 1
  else
    check "provision-server 幂等（PUT 覆盖同 ID）" 0
  fi
  grep -qF 'shared' "$PROV"
  check "provision-server 规则带共享标记" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'projectId' "$PROV"
  check "provision-server 规则带项目归属" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '/api/skills' "$PROV"
  check "provision-server 下发服务器技能到平台" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'server-skills' "$PROV"
  check "provision-server 技能默认取 assets/server-skills" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '/api/agents' "$PROV"
  check "provision-server 把技能挂到项目角色" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'workflowIds' "$PROV"
  check "provision-server 规则绑定工作流（全局注入）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '/api/workflows' "$PROV"
  check "provision-server 发现工作流" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'sha256' "$PROV"
  check "provision-server 校验技能内容漂移（sha256 对比后重建）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'api/skills?id=' "$PROV"
  check "provision-server 漂移时删除旧技能（卸挂→取消共享→删除→重建）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF -- '--loop-file' "$PROV"
  check "provision-server 支持可选导入起步 LOOP" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'create-only' "$PROV"
  check "provision-server LOOP 导入 create-only（已存在即跳过）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'Devflow-Local-2026!x7' "$PROV"
  check "provision-server 未设置密码时回退到文档默认密码" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '能力同步' "$PROV"
  check "provision-server 已存在角色做能力同步（不覆盖界面 prompt）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
else
  check "provision-server.sh 存在" 0
fi

# --- bootstrap-server：非交互建管理员并串调预置 ---
BOOT="$ROOT/scripts/bootstrap-server.sh"
if [ -f "$BOOT" ]; then
  grep -qF 'LOOPFORGE_ADMIN_PASSWORD' "$BOOT"
  check "bootstrap-server 密码只从环境变量读取" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if grep -qE 'read -r -p|read -p' "$BOOT"; then
    check "bootstrap-server 无交互提示" 0
  else
    check "bootstrap-server 无交互提示" 1
  fi
  WAP="$ROOT/scripts/write-admin-password.sh"
  if [ -f "$WAP" ]; then
    grep -qF 'loopforge-account' "$WAP"
    check "密码写入脚本经容器内 loopforge-account 建管理员" "$([ $? -eq 0 ] && echo 1 || echo 0)"
    grep -qF -- '-admin' "$WAP"
    check "密码写入脚本创建管理员权限账号" "$([ $? -eq 0 ] && echo 1 || echo 0)"
    grep -qE 'exec -T' "$WAP"
    check "密码写入脚本经容器 exec 建号（非宿主直连）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
    grep -qF 'write-admin-password.sh' "$BOOT"
    check "bootstrap-server 复用统一密码写入脚本" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  else
    check "write-admin-password.sh 存在" 0
  fi
  grep -qF 'provision-server' "$BOOT"
  check "bootstrap-server 串联 provision-server 完成预置" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'team-delivery.loop.json' "$BOOT"
  check "bootstrap-server 默认导入起步 LOOP" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'assets/mcp/server-mcps.json' "$BOOT"
  check "bootstrap-server 默认下发 MCP 清单" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF 'Devflow-Local-2026!x7' "$BOOT"
  check "bootstrap-server 未设置密码时回退到文档默认密码" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF '/api/auth/password' "$BOOT"
  check "bootstrap-server 轮换后用登录接口自校验密码" "$([ $? -eq 0 ] && echo 1 || echo 0)"
else
  check "bootstrap-server.sh 存在" 0
fi

# --- devflow 统一入口：分发全部脚本 + 一键初始化/删除 + 交互菜单 ---
DEVFLOW="$ROOT/scripts/devflow.sh"
if [ -f "$DEVFLOW" ]; then
  ok=1
  for s in init teardown doctor configure check-versions install-dev install-cbm cbm-stop bootstrap-server provision-server; do
    grep -qF "$s" "$DEVFLOW" || ok=0
  done
  check "devflow 入口分发 init/teardown 与全部 8 个脚本" "$ok"
  grep -qF '一键初始化 1/5' "$DEVFLOW"
  check "devflow 一键初始化串起五步（版本→自检→env→起平台→资产）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  grep -qF -- '--purge-data' "$DEVFLOW" && grep -qF 'down -v' "$DEVFLOW"
  check "devflow 一键删除区分容器移除与数据卷清除（purge 需显式确认）" "$([ $? -eq 0 ] && echo 1 || echo 0)"
  if printf '0\n' | bash "$DEVFLOW" >/dev/null 2>&1; then
    check "devflow 菜单 0/EOF 干净退出" 1
  else
    check "devflow 菜单 0/EOF 干净退出" 0
  fi
  if bash "$DEVFLOW" devflow-no-such-cmd >/dev/null 2>&1; then
    check "devflow 未知子命令显式报错退出" 0
  else
    check "devflow 未知子命令显式报错退出" 1
  fi
else
  check "devflow.sh 存在" 0
fi

# --- 服务器端 MCP 清单：默认文件存在且条目形状合法（http 需 url，stdio 需 command）---
MCP_JSON="$ROOT/assets/mcp/server-mcps.json"
if [ -f "$MCP_JSON" ] && node -e '
const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));
if (!Array.isArray(d)) process.exit(1);
for (const s of d) {
  if (!s.id || !s.name) process.exit(2);
  if (s.transport === "http" && !/^https?:\/\//.test(s.url || "")) process.exit(3);
  if (s.transport !== "http" && !s.command) process.exit(4);
}' "$MCP_JSON" 2>/dev/null; then
  check "server-mcps.json 为合法 MCP 条目数组" 1
else
  check "server-mcps.json 为合法 MCP 条目数组" 0
fi

# --- 起步 LOOP：角色与工作流定义随发行版分发，结构必须可被平台接受 ---
LOOP_JSON="$ROOT/assets/loops/team-delivery.loop.json"
if [ -f "$LOOP_JSON" ]; then
  node -e '
const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));
const roleIds=(d.roles||[]).map(r=>r.id);
if (roleIds.length!==5 || new Set(roleIds).size!==5) process.exit(1);
const nodes=(d.workflow&&d.workflow.nodes)||[];
const nodeIds=new Set(nodes.map(n=>n.id));
for (const n of nodes) {
  if (n.type==="agent" && !roleIds.includes(n.agentId)) process.exit(2);
  if (n.rejectTo && !nodeIds.has(n.rejectTo)) process.exit(3);
}
for (const e of (d.workflow.edges||[])) {
  if (!nodeIds.has(e.source) || !nodeIds.has(e.target)) process.exit(4);
}
const n6=nodes.find(n=>n.id==="N6");
if (!n6 || n6.type!=="script" || !/\bexit 1\b/.test(n6.script||"")) process.exit(5);
for (const r of (d.roles||[])) { if (!r.knowledgeBase) process.exit(6); }
const mcpPlan={ "loop-clarify":["cbm-graph"], "loop-design":["cbm-graph"],
  "loop-implement":["cbm-graph","chrome-devtools"], "loop-review":["cbm-graph","chrome-devtools"],
  "loop-report":["cbm-graph"] };
for (const r of (d.roles||[])) {
  const want=mcpPlan[r.id];
  if (want) { if (!Array.isArray(r.mcpServers) || JSON.stringify(r.mcpServers)!==JSON.stringify(want)) process.exit(7); }
  else if (Object.prototype.hasOwnProperty.call(r,"mcpServers")) process.exit(8);
}
process.exit(0);
' "$LOOP_JSON"
  RC=$?
  case "$RC" in
    0) check "起步 LOOP：5 角色、agentId 与 rejectTo/edges 可解析、N6 测试节点 fail-closed 占位" 1 ;;
    1|2|3|4) check "起步 LOOP：5 角色、agentId 与 rejectTo/edges 可解析、N6 测试节点 fail-closed 占位" 0 ;;
    5) check "起步 LOOP：5 角色、agentId 与 rejectTo/edges 可解析、N6 测试节点 fail-closed 占位" 0 ;;
    6) check "起步 LOOP：角色缺失 knowledgeBase" 0 ;;
    7|8) check "起步 LOOP：角色 mcpServers 预置与发行版约定不符" 0 ;;
    *) check "起步 LOOP：JSON 解析失败" 0 ;;
  esac
else
  check "assets/loops/team-delivery.loop.json 存在" 0
fi

echo "----"; echo "通过=$PASS 失败=$FAIL"
[ "$FAIL" -eq 0 ]
