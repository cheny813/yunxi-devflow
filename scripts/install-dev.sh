#!/usr/bin/env bash
# 配置开发机：接通 CodeBuddy 的 MCP 配置，复制团队资产与随仓库分发的官方技能。
# codebase-memory-mcp 由 install-cbm.sh 单独安装；本脚本只注册 chrome-devtools MCP。
# 刻意避免把远程脚本通过管道送入 bash；所有资产都来自本仓库或固定版本的官方包。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1090
source "$ROOT/versions.env"

if [ -z "${CHROME_DEVTOOLS_MCP_VERSION:-}" ]; then
  echo "versions.env 缺少 CHROME_DEVTOOLS_MCP_VERSION，无法注册 chrome-devtools MCP。" >&2
  exit 1
fi

echo "codebase-memory-mcp 固定版本：${CBM_VERSION}（安装见 install-cbm.sh）"
echo "chrome-devtools-mcp 固定版本：${CHROME_DEVTOOLS_MCP_VERSION}"
echo "本脚本只注册固定版本的 npx 启动命令，首次连接时由 npx 从官方 npm 包获取。"

# 把 chrome-devtools MCP 合并进 CodeBuddy 用户级配置，而不是覆盖整份文件：
# 同事可能已在 mcp.json 里配置了其它服务器，重复运行本脚本应幂等更新固定版本。
# node 是 chrome-devtools MCP 的运行前提，这里也用它做无第三方依赖的 JSON 合并。
if ! command -v node >/dev/null 2>&1; then
  echo "未找到 node；chrome-devtools MCP 需要 Node.js 20.19+。" >&2
  exit 1
fi
MCP_CONFIG="${CODEBUDDY_MCP_CONFIG:-$HOME/.codebuddy/mcp.json}"
mkdir -p "$(dirname "$MCP_CONFIG")"
node - "$MCP_CONFIG" "$CHROME_DEVTOOLS_MCP_VERSION" <<'NODE'
const fs = require('fs');
const [path, version] = process.argv.slice(2);
let cfg = {};
if (fs.existsSync(path)) {
  const raw = fs.readFileSync(path, 'utf8').trim();
  if (raw) cfg = JSON.parse(raw);
}
cfg.mcpServers = cfg.mcpServers || {};
cfg.mcpServers['chrome-devtools'] = {
  type: 'stdio',
  command: 'npx',
  args: ['-y', `chrome-devtools-mcp@${version}`],
  disabled: false,
};
fs.writeFileSync(path, JSON.stringify(cfg, null, 2) + '\n', 'utf8');
NODE
echo "chrome-devtools MCP 已注册（npx -y chrome-devtools-mcp@${CHROME_DEVTOOLS_MCP_VERSION}）：${MCP_CONFIG}"

# 把团队资产与官方 chrome-devtools 技能复制到用户的 CodeBuddy 技能目录。
# 发行版只管辖下列自有命名的技能；同名目标已存在时显式告知将更新，不做静默覆盖。
# 约定：进入 assets/ 的技能必须使用发行版自有命名，避开社区/个人技能的常见名称，
# 否则 install-dev 会覆盖使用者已有的同名技能。
SKILLS_TARGET="${CODEBUDDY_SKILLS_DIR:-$HOME/.codebuddy/skills}"
if [ -d "$SKILLS_TARGET/codebase-memory-team" ]; then
  echo "检测到已存在的 codebase-memory-team，将更新为随仓库分发的版本（该名称由发行版管辖）。"
fi
mkdir -p "$SKILLS_TARGET/codebase-memory-team"
cp -R "$ROOT/assets/skills/codebase-memory-team/." "$SKILLS_TARGET/codebase-memory-team/"
echo "团队技能已安装到 $SKILLS_TARGET/codebase-memory-team"

CDP_SKILLS_SOURCE="$ROOT/assets/vendor/chrome-devtools-mcp"
OFFICIAL_COUNT=0
for skill_dir in "$CDP_SKILLS_SOURCE"/*/; do
  [ -f "$skill_dir/SKILL.md" ] || continue
  skill_name="$(basename "$skill_dir")"
  if [ -d "$SKILLS_TARGET/$skill_name" ]; then
    echo "检测到已存在的 $skill_name，将更新为官方包随附版本（该名称由发行版管辖）。"
  fi
  mkdir -p "$SKILLS_TARGET/$skill_name"
  cp -R "$skill_dir." "$SKILLS_TARGET/$skill_name/"
  OFFICIAL_COUNT=$((OFFICIAL_COUNT + 1))
done
echo "chrome-devtools 官方技能已安装到 $SKILLS_TARGET（共 ${OFFICIAL_COUNT} 个）。"
echo "chrome-devtools MCP 需要本机 Node.js 20.19+；首次连接时由 npx 下载固定版本。"

# 把团队 LOOP 模板与规则作为参考资产留在仓库中供取用。
echo "LOOP 资产位于：$ROOT/assets/loops"
echo "规则资产位于：$ROOT/assets/rules"
