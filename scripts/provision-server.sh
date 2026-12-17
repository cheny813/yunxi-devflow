#!/usr/bin/env bash
# 服务端资产预置：把团队规则（可选 MCP）幂等写入 LoopForge 平台。
# 资产的真相源是平台数据库；本脚本是幂等写入器，重复运行覆盖同 ID。
# 平台原生通道：run 启动物化时会把规则/MCP 注入 sandbox 内执行器。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

BASE_URL="http://127.0.0.1:8090"
USER_NAME="devflow-admin"
PROJECT_ID=""
PROJECT_NAME=""
MCP_FILE=""
LOOP_FILE=""

usage() {
  echo "用法: provision-server.sh [--base-url URL] [--user NAME] --project ID [--project-name NAME] [--loop-file FILE] [--mcp-file FILE]" >&2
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
  echo "缺少 --project（规则与 MCP 都挂在项目下）。" >&2
  usage
fi
if [ -z "${LOOPFORGE_ADMIN_PASSWORD:-}" ]; then
  # 未设置时使用文档默认密码（见 docs/server-quickstart.md）。仅限本机/内网试用；
  # 正式环境必须用环境变量覆盖，密码不落盘的原则以环境变量方式继续成立。
  LOOPFORGE_ADMIN_PASSWORD='Devflow-Local-2026!x7'
  echo "未设置 LOOPFORGE_ADMIN_PASSWORD，使用文档默认密码（仅限本机试用；正式环境请用环境变量覆盖）。"
fi
# 去除结尾 CR/LF（与 bootstrap-server.sh 同构）：复制粘贴的环境变量可能带回车
# 结尾，登录请求体用原始值会与 loopforge-account 落库值（它对结尾 LF/CR 各剥
# 一次）不一致导致 401。
while :; do
  case "$LOOPFORGE_ADMIN_PASSWORD" in
    *$'\r') LOOPFORGE_ADMIN_PASSWORD="${LOOPFORGE_ADMIN_PASSWORD%$'\r'}" ;;
    *$'\n') LOOPFORGE_ADMIN_PASSWORD="${LOOPFORGE_ADMIN_PASSWORD%$'\n'}" ;;
    *) break ;;
  esac
done
export LOOPFORGE_ADMIN_PASSWORD
if ! command -v node >/dev/null 2>&1; then
  echo "未找到 node（JSON 构造与解析需要，与 install-dev.sh 同一依赖）。" >&2
  exit 1
fi
PROJECT_NAME="${PROJECT_NAME:-$PROJECT_ID}"

# 1/7 等待平台健康。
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
echo "1/7 平台就绪：$BASE_URL"

JAR="$(mktemp)"
BODIES="$(mktemp)"
BIND_FILE="$(mktemp)"
trap 'rc=$?; rm -f "$JAR" "$JAR.body" "$BODIES" "$BIND_FILE" >/dev/null 2>&1 || true; exit $rc' EXIT

# 2/7 登录拿会话 cookie（登录接口要求同源 Origin）。
LOGIN_BODY="$(LOGIN_USER="$USER_NAME" LOGIN_PASS="$LOOPFORGE_ADMIN_PASSWORD" node -e '
process.stdout.write(JSON.stringify({login: process.env.LOGIN_USER, password: process.env.LOGIN_PASS}));')"
STATUS="$(printf '%s' "$LOGIN_BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -c "$JAR" \
  -X POST "$BASE_URL/api/auth/password" \
  -H "Origin: $BASE_URL" -H 'Content-Type: application/json' --data-binary @-)"
if [ "$STATUS" != "200" ]; then
  echo "登录失败（HTTP $STATUS）：检查用户名与 LOOPFORGE_ADMIN_PASSWORD；若控制台残留过旧的环境变量值，先清除它（unset LOOPFORGE_ADMIN_PASSWORD）再重跑。" >&2
  exit 1
fi
echo "2/7 已登录：$USER_NAME"

# 3/7 确保项目存在；已存在则不重复 POST，避免覆盖既有项目设置。
FOUND="$(curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/projects?scope=all" \
  | PROJECT_ID="$PROJECT_ID" node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  const items=JSON.parse(raw);
  process.stdout.write(items.some(p=>p.id===process.env.PROJECT_ID)?"exists":"absent");
});')" || { echo "读取项目列表失败。" >&2; exit 1; }
if [ "$FOUND" = "exists" ]; then
  echo "3/7 项目已存在，直接复用：$PROJECT_ID"
else
  CREATE_BODY="$(PROJECT_ID="$PROJECT_ID" PROJECT_NAME="$PROJECT_NAME" node -e '
process.stdout.write(JSON.stringify({id: process.env.PROJECT_ID, name: process.env.PROJECT_NAME}));')"
  CSTATUS="$(printf '%s' "$CREATE_BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
    -X POST "$BASE_URL/api/projects" -H 'Content-Type: application/json' --data-binary @-)"
  if [ "$CSTATUS" != "200" ]; then
    echo "创建项目失败（HTTP $CSTATUS）。" >&2
    exit 1
  fi
  echo "3/7 已创建项目：$PROJECT_ID（$PROJECT_NAME）"
fi

# 4/7 可选：导入起步 LOOP（create-only：角色与工作流已存在即跳过，
# 不覆盖平台界面上的后续修改；重 PUT 工作流需要 Revision 匹配，跳过正是为此）。
# 角色先建、工作流后建——工作流节点以 agentId 引用角色。
# LOOP 导入放在规则下发之前：工作流先落库，同一次运行里规则就能绑上 workflowIds。
if [ -n "$LOOP_FILE" ]; then
  if [ ! -f "$LOOP_FILE" ]; then
    echo "LOOP 定义文件不存在：$LOOP_FILE" >&2
    exit 1
  fi
  LOOP_FILE_PATH="$LOOP_FILE" PROJECT_ID="$PROJECT_ID" node -e '
const fs=require("fs");
const d=JSON.parse(fs.readFileSync(process.env.LOOP_FILE_PATH,"utf8"));
for (const r of (d.roles||[])) {
  const b=Object.assign({},r,{projectId:process.env.PROJECT_ID});
  process.stdout.write("role\t"+r.id+"\t"+JSON.stringify(b)+"\n");
}
const w=Object.assign({},d.workflow,{projectId:process.env.PROJECT_ID});
process.stdout.write("workflow\t"+d.workflow.id+"\t"+JSON.stringify(w)+"\n");
' > "$BODIES"
  while IFS=$'\t' read -r KIND ID BODY; do
    [ -n "$KIND" ] || continue
    if [ "$KIND" = "role" ]; then
      FOUND="$(curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/agents?projectId=$PROJECT_ID" \
        | ID="$ID" node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  process.stdout.write(JSON.parse(raw).some(a=>a.id===process.env.ID)?"exists":"absent");
});')" || { echo "读取角色列表失败。" >&2; exit 1; }
      if [ "$FOUND" = "exists" ]; then
        # 能力同步：角色已存在时不覆盖 prompt 等界面修改（create-only），
        # 只把定义文件里声明的能力（knowledgeBase/platformMcp/mcpServers）同步
        # 上去——prompt 取平台现值，能力取文件值；mcpServers 仅在文件声明了该键
        # 时才同步（文件未表态的角色保留平台现值，不清空手工引用）。
        # 无差异则跳过。
        MERGE_BODY="$(ID="$ID" PROJECT_ID="$PROJECT_ID" LOOP_FILE_PATH="$LOOP_FILE" node -e '
const fs=require("fs");
const d=JSON.parse(fs.readFileSync(process.env.LOOP_FILE_PATH,"utf8"));
const want=(d.roles||[]).find(r=>r.id===process.env.ID)||{};
let out="";
process.stdin.on("data",x=>out+=x).on("end",()=>{
  const a=JSON.parse(out).find(x=>x.id===process.env.ID);
  if(!a){process.exit(0);}
  const curKB=!!a.knowledgeBase, wantKB=!!want.knowledgeBase;
  const curPM=!!a.platformMcp, wantPM=!!want.platformMcp;
  const declaresMCP=Object.prototype.hasOwnProperty.call(want,"mcpServers");
  const curMCP=JSON.stringify(a.mcpServers||[]), wantMCP=JSON.stringify(want.mcpServers||[]);
  if(curKB===wantKB && curPM===wantPM && (!declaresMCP || curMCP===wantMCP)){console.log("insync");return;}
  a.knowledgeBase=wantKB; a.platformMcp=wantPM;
  if(declaresMCP) a.mcpServers=want.mcpServers;
  console.log(JSON.stringify(a));
});' <<< "$(curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/agents?projectId=$PROJECT_ID")")" || { echo "读取角色失败：$ID。" >&2; exit 1; }
        if [ "$MERGE_BODY" = "insync" ] || [ -z "$MERGE_BODY" ]; then
          echo "4/7 角色已存在，能力无差异，跳过：$ID"
        else
          RSTATUS="$(printf '%s' "$MERGE_BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
            -X PUT "$BASE_URL/api/agents" -H 'Content-Type: application/json' --data-binary @-)"
          if [ "$RSTATUS" != "200" ]; then
            echo "同步角色能力失败：$ID（HTTP $RSTATUS）。" >&2
            exit 1
          fi
          echo "4/7 已同步角色能力定义（prompt 保留界面现值）：$ID"
        fi
      else
        RSTATUS="$(printf '%s' "$BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
          -X PUT "$BASE_URL/api/agents" -H 'Content-Type: application/json' --data-binary @-)"
        if [ "$RSTATUS" != "200" ]; then
          echo "创建角色 $ID 失败（HTTP $RSTATUS）。" >&2
          exit 1
        fi
        echo "4/7 已创建角色：$ID"
      fi
    else
      FOUND="$(curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/workflows?projectId=$PROJECT_ID" \
        | ID="$ID" node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  process.stdout.write(JSON.parse(raw).some(w=>w.id===process.env.ID)?"exists":"absent");
});')" || { echo "读取工作流列表失败。" >&2; exit 1; }
      if [ "$FOUND" = "exists" ]; then
        echo "4/7 工作流已存在，跳过（create-only，不覆盖界面修改）：$ID"
      else
        WSTATUS="$(printf '%s' "$BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
          -X PUT "$BASE_URL/api/workflows" -H 'Content-Type: application/json' --data-binary @-)"
        if [ "$WSTATUS" != "200" ]; then
          echo "创建工作流 $ID 失败（HTTP $WSTATUS）。" >&2
          exit 1
        fi
        echo "4/7 已导入工作流：$ID"
      fi
    fi
  done < "$BODIES"
else
  echo "4/7 未提供 --loop-file，跳过 LOOP 导入。"
fi

# 5/7 下发规则：assets/rules/*.md → 共享 + 工作流全局规则（PUT 覆盖同 ID，幂等）。
# 含中文的请求体一律经 stdin（--data-binary @-）传给 curl：
# Windows 原生 curl 的 argv 链路会把 UTF-8 多字节写坏。
# 规则只有在以下两种情况下才会进入 run：被角色显式挂载，或 global 标记 +
# 精确的工作流 ID（平台按 workflowIds 精确匹配，不支持"空=全部"）。
# 因此这里同时下发 global 标记并绑定项目工作流；平台上还没有工作流时
# 只落库不绑定——导入起步 LOOP 后重跑本脚本即自动补齐（幂等 PUT）。
RULES_DIR="$ROOT/assets/rules"
WORKFLOW_IDS="$(curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/workflows?projectId=$PROJECT_ID" \
  | node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  const a=JSON.parse(raw);
  process.stdout.write(a.map(w=>w.id).join("\n"));
});')" || WORKFLOW_IDS=""
if [ -z "$WORKFLOW_IDS" ]; then
  echo "警告：平台项目下尚未发现工作流，规则已落库但暂不绑定节点——导入起步 LOOP 后重跑本脚本即自动补齐。"
fi
PUBLISHED=0
for f in "$RULES_DIR"/*.md; do
  [ -f "$f" ] || continue
  RULE_ID="$(basename "$f" .md | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  RULE_BODY="$(RULE_ID="$RULE_ID" RULE_NAME="$(basename "$f" .md)" PROJECT_ID="$PROJECT_ID" RULE_FILE="$f" WORKFLOW_IDS="$WORKFLOW_IDS" node -e '
const fs=require("fs");
const wfs=(process.env.WORKFLOW_IDS||"").split("\n").filter(Boolean);
process.stdout.write(JSON.stringify({
  id: process.env.RULE_ID,
  name: process.env.RULE_NAME,
  projectId: process.env.PROJECT_ID,
  shared: true,
  description: "随发行版预置的团队工作流规则（assets/rules）",
  content: fs.readFileSync(process.env.RULE_FILE, "utf8"),
  priority: 10,
  global: true,
  workflowIds: wfs
}));')"
  RSTATUS="$(printf '%s' "$RULE_BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
    -X PUT "$BASE_URL/api/rules" -H 'Content-Type: application/json' --data-binary @-)"
  if [ "$RSTATUS" != "200" ]; then
    echo "下发规则 $RULE_ID 失败（HTTP $RSTATUS）。" >&2
    exit 1
  fi
  PUBLISHED=$((PUBLISHED + 1))
done
echo "5/7 已下发规则 $PUBLISHED 条（共享 + 工作流全局标记，PUT 覆盖同 ID，重复运行幂等）"

# 6/7 下发服务器技能：assets/server-skills/*/SKILL.md → 平台技能 + 挂到项目角色。
# 技能没有全局注入旁路：只有挂在角色 skills 清单里的技能才会被 run 物化。
# 因此 PUT 技能后，随即把它追加到本项目自有角色的 skills（共享/平台级角色不动，
# 幂等：已挂载的角色跳过）；平台还没有角色时先落库，建角色后重跑本脚本即补挂。
SKILLS_DIR="$ROOT/assets/server-skills"
SKILL_COUNT=0
for d in "$SKILLS_DIR"/*/; do
  [ -f "$d/SKILL.md" ] || continue
  SKILL_ID="$(basename "$d" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  # 内容漂移检测：平台对已存在技能的 PUT 只更新元数据、保留内容（平台 API 语义），
  # 因此对比本地与平台侧 SKILL.md 的 SHA-256；不一致时执行
  # 「卸挂 → 取消共享 → 删除 → 重建」，随后的挂载循环会重新挂上。
  LOCAL_SHA="$(sha256sum "$d/SKILL.md" | cut -d' ' -f1)"
  REMOTE_SHA="$(curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/skills?projectId=$PROJECT_ID" \
    | SKILL_ID="$SKILL_ID" node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  const s=JSON.parse(raw).find(x=>x.id===process.env.SKILL_ID);
  if(!s){process.stdout.write("absent");return;}
  const ref=(s.fileRefs||[]).find(r=>r.path==="SKILL.md");
  process.stdout.write(ref?ref.sha256:"unknown");
});')" || REMOTE_SHA=""
  if [ -n "$REMOTE_SHA" ] && [ "$REMOTE_SHA" != "absent" ] && [ "$REMOTE_SHA" != "$LOCAL_SHA" ]; then
    echo "检测到技能内容漂移：$SKILL_ID，执行重建（卸挂 → 取消共享 → 删除 → 重建）。"
    curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/agents?projectId=$PROJECT_ID" \
      | SKILL_ID="$SKILL_ID" PROJECT_ID="$PROJECT_ID" node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  const agents=JSON.parse(raw);
  for (const a of agents) {
    if (a.projectId !== process.env.PROJECT_ID) continue;
    if (!(a.skills||[]).includes(process.env.SKILL_ID)) continue;
    a.skills=a.skills.filter(x=>x!==process.env.SKILL_ID);
    process.stdout.write(a.id+"\t"+JSON.stringify(a)+"\n");
  }
});' > "$BIND_FILE"
    while IFS=$'\t' read -r AGENT_ID AGENT_BODY; do
      [ -n "$AGENT_ID" ] || continue
      printf '%s' "$AGENT_BODY" | curl -sS -o /dev/null -w '' --max-time 10 -b "$JAR" \
        -X PUT "$BASE_URL/api/agents" -H 'Content-Type: application/json' --data-binary @- || {
          echo "卸挂失败：角色 $AGENT_ID。" >&2; exit 1; }
    done < "$BIND_FILE"
    printf '%s' "{\"id\":\"$SKILL_ID\",\"name\":\"$(basename "$d")\",\"projectId\":\"$PROJECT_ID\",\"shared\":false}" \
      | curl -sS -o /dev/null -w '' --max-time 10 -b "$JAR" \
        -X PUT "$BASE_URL/api/skills" -H 'Content-Type: application/json' --data-binary @- || {
          echo "取消共享失败：技能 $SKILL_ID。" >&2; exit 1; }
    DSTATUS="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
      -X DELETE "$BASE_URL/api/skills?id=$SKILL_ID")"
    if [ "$DSTATUS" != "204" ]; then
      echo "删除旧内容失败：技能 $SKILL_ID（HTTP $DSTATUS）。" >&2
      exit 1
    fi
  fi
  SKILL_BODY="$(SKILL_ID="$SKILL_ID" SKILL_NAME="$(basename "$d")" PROJECT_ID="$PROJECT_ID" SKILL_FILE="$d/SKILL.md" node -e '
const fs=require("fs");
process.stdout.write(JSON.stringify({
  id: process.env.SKILL_ID,
  name: process.env.SKILL_NAME,
  projectId: process.env.PROJECT_ID,
  shared: true,
  description: "随发行版预置的服务器端技能（assets/server-skills）",
  content: fs.readFileSync(process.env.SKILL_FILE, "utf8")
}));')"
  SSTATUS="$(printf '%s' "$SKILL_BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
    -X PUT "$BASE_URL/api/skills" -H 'Content-Type: application/json' --data-binary @-)"
  if [ "$SSTATUS" != "200" ]; then
    echo "下发技能 $SKILL_ID 失败（HTTP $SSTATUS）。" >&2
    exit 1
  fi
  SKILL_COUNT=$((SKILL_COUNT + 1))
  curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/agents?projectId=$PROJECT_ID" \
    | SKILL_ID="$SKILL_ID" PROJECT_ID="$PROJECT_ID" node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  const agents=JSON.parse(raw);
  for (const a of agents) {
    if (a.projectId !== process.env.PROJECT_ID) continue;
    if ((a.skills||[]).includes(process.env.SKILL_ID)) continue;
    a.skills=[...(a.skills||[]),process.env.SKILL_ID];
    process.stdout.write(a.id+"\t"+JSON.stringify(a)+"\n");
  }
});' > "$BIND_FILE"
  BOUND=0
  while IFS=$'\t' read -r AGENT_ID AGENT_BODY; do
    [ -n "$AGENT_ID" ] || continue
    ASTATUS="$(printf '%s' "$AGENT_BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
      -X PUT "$BASE_URL/api/agents" -H 'Content-Type: application/json' --data-binary @-)"
    if [ "$ASTATUS" = "200" ]; then
      echo "已挂载：技能 $SKILL_ID → 角色 $AGENT_ID"
      BOUND=$((BOUND + 1))
    else
      echo "技能挂载失败：角色 $AGENT_ID（HTTP $ASTATUS）。" >&2
      exit 1
    fi
  done < "$BIND_FILE"
done
if [ "$SKILL_COUNT" -gt 0 ]; then
  echo "6/7 已下发服务器技能 $SKILL_COUNT 个（并挂载到项目自有角色，幂等）"
else
  echo "6/7 assets/server-skills 下暂无技能，跳过。"
fi

# 7/7 可选：下发 MCP 定义；并回读校验写入结果。
# node 只负责解析出「id<TAB>body」行，HTTP 一律由 bash 侧 curl 执行
# （node 直接 spawn 的 curl.exe 不识别 /dev/null，会报写失败）。
if [ -n "$MCP_FILE" ]; then
  MCP_FILE_PATH="$MCP_FILE" node -e '
const fs=require("fs");
const d=JSON.parse(fs.readFileSync(process.env.MCP_FILE_PATH,"utf8"));
const items=Array.isArray(d)?d:(d.mcpServers||[]);
for (const s of items) process.stdout.write(s.id+"\t"+JSON.stringify(s)+"\n");' > "$BODIES"
  echo "7/7 MCP 定义文件含 $(wc -l < "$BODIES" | tr -d " ") 个条目，逐个 PUT（需管理员）。"
  if [ ! -s "$BODIES" ]; then
    echo "7/7 MCP 清单为空数组，未下发条目（在 assets/mcp/server-mcps.json 添加后重跑本脚本）。"
  fi
  while IFS=$'\t' read -r MCP_ID MCP_BODY; do
    [ -n "$MCP_ID" ] || continue
    RSTATUS="$(printf '%s' "$MCP_BODY" | curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -b "$JAR" \
      -X PUT "$BASE_URL/api/mcp-servers" -H 'Content-Type: application/json' --data-binary @-)"
    if [ "$RSTATUS" = "200" ]; then
      echo "已下发：MCP $MCP_ID"
    else
      echo "下发 MCP $MCP_ID 失败（HTTP $RSTATUS）。" >&2
      exit 1
    fi
  done < "$BODIES"
else
  echo "7/7 未提供 --mcp-file，跳过 MCP 下发（可后续在平台界面或再跑本脚本补齐）。"
fi

echo "回读校验（平台侧现状）："
curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/rules?projectId=$PROJECT_ID" \
  | node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  for (const r of JSON.parse(raw)) console.log("  规则:", r.id, "|", r.name, "| shared:", !!r.shared, "| global:", !!r.global, "| workflows:", (r.workflowIds||[]).length);
});'
curl -fsS --max-time 10 -b "$JAR" "$BASE_URL/api/skills?projectId=$PROJECT_ID" \
  | node -e '
let raw="";process.stdin.on("data",d=>raw+=d).on("end",()=>{
  for (const s of JSON.parse(raw)) console.log("  技能:", s.id, "|", s.name, "| shared:", !!s.shared);
});'
echo "完成。run 物化时平台把全局规则与已挂载技能注入沙箱内执行器。"
