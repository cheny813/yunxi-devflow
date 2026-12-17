# 服务端资产预置：把团队规则、服务器技能（可选 MCP）幂等写入 LoopForge 平台。
# 资产的真相源是平台数据库；本脚本是幂等写入器，重复运行覆盖同 ID。
# 平台原生通道：run 启动物化时会把全局规则、已挂载技能与 MCP 注入沙箱内执行器。
param(
  [string]$BaseUrl = "http://127.0.0.1:8090",
  [string]$User = "devflow-admin",
  [Parameter(Mandatory = $true)][string]$Project,
  [string]$ProjectName,
  [string]$McpFile,
  [string]$LoopFile
)

$ErrorActionPreference = "Stop"

# PS 5.1 的 Invoke-RestMethod 对 JSON 数组响应不逐项展开管道输出，@(cmd) 会得到
# 「数组的数组」，foreach 迭代到的是整个列表而非单个元素。数组响应统一经此归一化。
function ConvertTo-ElementArray($value) {
  if ($value -is [array]) { return $value }
  return @($value)
}

if (-not $env:LOOPFORGE_ADMIN_PASSWORD) {
    # 未设置时使用文档默认密码（见 docs/server-quickstart.md）。仅限本机/内网试用；
    # 正式环境必须用环境变量覆盖，密码不落盘的原则以环境变量方式继续成立。
    $env:LOOPFORGE_ADMIN_PASSWORD = 'Devflow-Local-2026!x7'
    Write-Output "未设置 LOOPFORGE_ADMIN_PASSWORD，使用文档默认密码（仅限本机试用；正式环境请用环境变量覆盖）。"
}
# 去除结尾 CR/LF：控制台复制粘贴的环境变量可能带回车结尾，登录请求体用原始值
# 会与 loopforge-account 落库值（它对结尾 LF/CR 各剥一次）不一致导致 401。
$env:LOOPFORGE_ADMIN_PASSWORD = $env:LOOPFORGE_ADMIN_PASSWORD.TrimEnd("`r", "`n")
if ($ProjectName -eq "") { $ProjectName = $Project }

# 1/7 等待平台健康。
$ready = $false
for ($i = 0; $i -lt 60; $i++) {
  try {
    Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/health?ready=1" -TimeoutSec 3 | Out-Null
    $ready = $true
    break
  } catch { Start-Sleep -Seconds 1 }
}
if (-not $ready) { Write-Error "平台 $BaseUrl 未就绪（/api/health 60 秒内未通过）。" }
Write-Output "1/7 平台就绪：$BaseUrl"

# 2/7 登录拿会话 cookie（登录接口要求同源 Origin）。
$loginBody = @{ login = $User; password = $env:LOOPFORGE_ADMIN_PASSWORD } | ConvertTo-Json
try {
  Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/auth/password" -Headers @{ 'Origin' = $BaseUrl } `
    -ContentType "application/json; charset=utf-8" -Body $loginBody -TimeoutSec 10 -SessionVariable session | Out-Null
} catch {
  Write-Error "登录失败：检查用户名与 LOOPFORGE_ADMIN_PASSWORD；若控制台残留过旧的环境变量值，先清除它（Remove-Item Env:\LOOPFORGE_ADMIN_PASSWORD）再重跑。"
}
Write-Output "2/7 已登录：$User"

# 3/7 确保项目存在；已存在则不重复 POST，避免覆盖既有项目设置。
$projects = Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/projects?scope=all" -WebSession $session -TimeoutSec 10
if ($projects -isnot [array]) { $projects = @($projects) }
if ($projects | Where-Object { $_.id -eq $Project }) {
  Write-Output "3/7 项目已存在，直接复用：$Project"
} else {
  $createBody = @{ id = $Project; name = $ProjectName } | ConvertTo-Json
  Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/projects" -WebSession $session `
    -ContentType "application/json; charset=utf-8" -Body $createBody -TimeoutSec 10 | Out-Null
  Write-Output "3/7 已创建项目：$Project（$ProjectName）"
}

# 4/7 可选：导入起步 LOOP（create-only：角色与工作流已存在即跳过，
# 不覆盖平台界面上的后续修改；重 PUT 工作流需要 Revision 匹配，跳过正是为此）。
# 角色先建、工作流后建——工作流节点以 agentId 引用角色。
# LOOP 导入放在规则下发之前：工作流先落库，同一次运行里规则就能绑上 workflowIds。
if ($LoopFile -ne "") {
  if (-not (Test-Path -LiteralPath $LoopFile -PathType Leaf)) {
    Write-Error "LOOP 定义文件不存在：$LoopFile"
  }
  $loopDef = [IO.File]::ReadAllText($LoopFile) | ConvertFrom-Json
  foreach ($r in @($loopDef.roles)) {
    $existingAgents = ConvertTo-ElementArray (Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/agents?projectId=$Project" -WebSession $session -TimeoutSec 10)
    if ($existingAgents | Where-Object { $_.id -eq $r.id }) {
      # 能力同步：角色已存在时不覆盖 prompt 等界面修改（create-only），
      # 只把定义文件里声明的能力（knowledgeBase/platformMcp/mcpServers）同步
      # 上去——prompt 取平台现值，能力取文件值；mcpServers 仅在文件声明了该键
      # 时才同步（文件未表态的角色保留平台现值，不清空手工引用）。
      # 无差异则跳过。
      $a = $existingAgents | Where-Object { $_.id -eq $r.id } | Select-Object -First 1
      $curKB = [bool]$a.PSObject.Properties['knowledgeBase'].Value
      $curPM = [bool]$a.PSObject.Properties['platformMcp'].Value
      $wantKB = [bool]$r.PSObject.Properties['knowledgeBase'].Value
      $wantPM = [bool]$r.PSObject.Properties['platformMcp'].Value
      $declaresMcp = $r.PSObject.Properties['mcpServers'] -ne $null
      $curMcpJson = if ($a.PSObject.Properties['mcpServers']) { ($a.mcpServers | ConvertTo-Json -Depth 5 -Compress) } else { '[]' }
      $wantMcpJson = if ($declaresMcp) { ($r.mcpServers | ConvertTo-Json -Depth 5 -Compress) } else { '[]' }
      if ($curKB -eq $wantKB -and $curPM -eq $wantPM -and (-not $declaresMcp -or $curMcpJson -eq $wantMcpJson)) {
        Write-Output "4/7 角色已存在，能力无差异，跳过：$($r.id)"
      } else {
        $a | Add-Member -NotePropertyName knowledgeBase -NotePropertyValue $wantKB -Force
        $a | Add-Member -NotePropertyName platformMcp -NotePropertyValue $wantPM -Force
        if ($declaresMcp) {
          $a | Add-Member -NotePropertyName mcpServers -NotePropertyValue @($r.mcpServers) -Force
        }
        Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/agents" -WebSession $session `
          -ContentType "application/json; charset=utf-8" -Body ($a | ConvertTo-Json -Depth 20) -TimeoutSec 10 | Out-Null
        Write-Output "4/7 已同步角色能力定义（prompt 保留界面现值）：$($r.id)"
      }
    } else {
      $r | Add-Member -NotePropertyName projectId -NotePropertyValue $Project -Force
      $roleBody = $r | ConvertTo-Json -Depth 10
      Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/agents" -WebSession $session `
        -ContentType "application/json; charset=utf-8" -Body $roleBody -TimeoutSec 10 | Out-Null
      Write-Output "4/7 已创建角色：$($r.id)"
    }
  }
  $w = $loopDef.workflow
  $existingWorkflows = @()
  try {
    $existingWorkflows = ConvertTo-ElementArray (Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/workflows?projectId=$Project" -WebSession $session -TimeoutSec 10)
  } catch { $existingWorkflows = @() }
  if ($existingWorkflows | Where-Object { $_.id -eq $w.id }) {
    Write-Output "4/7 工作流已存在，跳过（create-only，不覆盖界面修改）：$($w.id)"
  } else {
    $w | Add-Member -NotePropertyName projectId -NotePropertyValue $Project -Force
    $wfJson = $w | ConvertTo-Json -Depth 20
    Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/workflows" -WebSession $session `
      -ContentType "application/json; charset=utf-8" -Body $wfJson -TimeoutSec 10 | Out-Null
    Write-Output "4/7 已导入工作流：$($w.id)"
  }
} else {
  Write-Output "4/7 未提供 -LoopFile，跳过 LOOP 导入。"
}

# 5/7 下发规则：assets/rules/*.md → 共享 + 工作流全局规则（PUT 覆盖同 ID，幂等）。
# 规则只有在被角色显式挂载，或 global 标记 + 精确工作流 ID 时才会进入 run
# （平台按 workflowIds 精确匹配，不支持"空=全部"）。平台上还没有工作流时
# 只落库不绑定——导入起步 LOOP 后重跑本脚本即自动补齐（幂等 PUT）。
$rulesDir = Join-Path $PSScriptRoot "..\assets\rules"
$workflows = @()
try {
  $workflows = ConvertTo-ElementArray (Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/workflows?projectId=$Project" -WebSession $session -TimeoutSec 10)
} catch { $workflows = @() }
$workflowIds = @($workflows | ForEach-Object { $_.id })
if ($workflowIds.Count -eq 0) {
  Write-Output "警告：平台项目下尚未发现工作流，规则已落库但暂不绑定节点——导入起步 LOOP 后重跑本脚本即自动补齐。"
}
$published = 0
foreach ($f in Get-ChildItem -Path $rulesDir -Filter *.md -File) {
  $ruleId = ($f.BaseName.ToLower() -replace "[^a-z0-9-]", "-")
  $ruleBody = @{
    id          = $ruleId
    name        = $f.BaseName
    projectId   = $Project
    shared      = $true
    description = "随发行版预置的团队工作流规则（assets/rules）"
    content     = [IO.File]::ReadAllText($f.FullName)
    priority    = 10
    global      = $true
    workflowIds = $workflowIds
  } | ConvertTo-Json -Depth 5
  Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/rules" -WebSession $session `
    -ContentType "application/json; charset=utf-8" -Body $ruleBody -TimeoutSec 10 | Out-Null
  $published++
}
Write-Output "5/7 已下发规则 $published 条（共享 + 工作流全局标记，PUT 覆盖同 ID，重复运行幂等）"

# 6/7 下发服务器技能：assets/server-skills/*/SKILL.md → 平台技能 + 挂到项目角色。
# 技能没有全局注入旁路：只有挂在角色 skills 清单里的技能才会被 run 物化。
# 因此 PUT 技能后，随即把它追加到本项目自有角色的 skills（共享/平台级角色不动，
# 幂等：已挂载的角色跳过）；平台还没有角色时先落库，建角色后重跑本脚本即补挂。
$skillsDir = Join-Path $PSScriptRoot "..\assets\server-skills"
$skillCount = 0
foreach ($d in Get-ChildItem -Path $skillsDir -Directory) {
  $skillFile = Join-Path $d.FullName "SKILL.md"
  if (-not (Test-Path -LiteralPath $skillFile -PathType Leaf)) { continue }
  $skillId = ($d.Name.ToLower() -replace "[^a-z0-9-]", "-")
  # 内容漂移检测：平台对已存在技能的 PUT 只更新元数据、保留内容（平台 API 语义），
  # 因此对比本地与平台侧 SKILL.md 的 SHA-256；不一致时执行
  # 「卸挂 → 取消共享 → 删除 → 重建」，随后的挂载循环会重新挂上。
  $localSha = (Get-FileHash -LiteralPath $skillFile -Algorithm SHA256).Hash.ToLower()
  $remoteSha = ""
  try {
    $existingSkills = ConvertTo-ElementArray (Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/skills?projectId=$Project" -WebSession $session -TimeoutSec 10)
    $remote = $existingSkills | Where-Object { $_.id -eq $skillId }
    if ($null -ne $remote) {
      $ref = @($remote.fileRefs) | Where-Object { $_.path -eq "SKILL.md" } | Select-Object -First 1
      if ($null -ne $ref) { $remoteSha = $ref.sha256.ToLower() }
    }
  } catch { $remoteSha = "" }
  if ($remoteSha -ne "" -and $remoteSha -ne $localSha) {
    Write-Output "检测到技能内容漂移：$skillId（local=$localSha remote=$remoteSha），执行重建（卸挂 → 取消共享 → 删除 → 重建）。"
    $mountedAgents = ConvertTo-ElementArray (Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/agents?projectId=$Project" -WebSession $session -TimeoutSec 10)
    foreach ($a in $mountedAgents) {
      if ($a.projectId -ne $Project) { continue }
      $skillsProp = $a.PSObject.Properties['skills']
      if ($null -eq $skillsProp) { continue }
      if (@($skillsProp.Value) -notcontains $skillId) { continue }
      $a.skills = @($skillsProp.Value) | Where-Object { $_ -ne $skillId }
      $unmountBody = $a | ConvertTo-Json -Depth 20
      Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/agents" -WebSession $session `
        -ContentType "application/json; charset=utf-8" -Body $unmountBody -TimeoutSec 10 | Out-Null
    }
    $unshareBody = @{ id = $skillId; name = $d.Name; projectId = $Project; shared = $false } | ConvertTo-Json
    Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/skills" -WebSession $session `
      -ContentType "application/json; charset=utf-8" -Body $unshareBody -TimeoutSec 10 | Out-Null
    Invoke-RestMethod -Method Delete -Uri "$BaseUrl/api/skills?id=$skillId" -WebSession $session -TimeoutSec 10 | Out-Null
  }
  $skillBody = @{
    id          = $skillId
    name        = $d.Name
    projectId   = $Project
    shared      = $true
    description = "随发行版预置的服务器端技能（assets/server-skills）"
    content     = [IO.File]::ReadAllText($skillFile)
  } | ConvertTo-Json -Depth 5
  Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/skills" -WebSession $session `
    -ContentType "application/json; charset=utf-8" -Body $skillBody -TimeoutSec 10 | Out-Null
  $skillCount++
  $agents = ConvertTo-ElementArray (Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/agents?projectId=$Project" -WebSession $session -TimeoutSec 10)
  foreach ($a in $agents) {
    if ($a.projectId -ne $Project) { continue }
    $current = @()
    $skillsProp = $a.PSObject.Properties['skills']
    if ($null -ne $skillsProp) { $current = @($skillsProp.Value) }
    if ($current -contains $skillId) { continue }
    $a | Add-Member -NotePropertyName skills -NotePropertyValue ($current + $skillId) -Force
    $agentBody = $a | ConvertTo-Json -Depth 20
    Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/agents" -WebSession $session `
      -ContentType "application/json; charset=utf-8" -Body $agentBody -TimeoutSec 10 | Out-Null
    Write-Output "已挂载：技能 $skillId → 角色 $($a.id)"
  }
}
if ($skillCount -gt 0) {
  Write-Output "6/7 已下发服务器技能 $skillCount 个（并挂载到项目自有角色，幂等）"
} else {
  Write-Output "6/7 assets/server-skills 下暂无技能，跳过。"
}

# 7/7 可选：下发 MCP 定义；并回读校验写入结果。
if ($McpFile -ne "") {
  $defs = [IO.File]::ReadAllText($McpFile) | ConvertFrom-Json
  $items = $defs
  if ($defs.PSObject.Properties.Name -contains "mcpServers") { $items = $defs.mcpServers }
  if ($items -isnot [array]) { $items = @($items) }
  if ($items.Count -eq 0) {
    Write-Output "7/7 MCP 清单为空数组，未下发条目（在 assets/mcp/server-mcps.json 添加后重跑本脚本）。"
  } else {
    Write-Output "7/7 MCP 定义文件含 $($items.Count) 个条目，逐个 PUT（需管理员）。"
    foreach ($s in $items) {
      $mcpBody = $s | ConvertTo-Json -Depth 20
      Invoke-RestMethod -Method Put -Uri "$BaseUrl/api/mcp-servers" -WebSession $session `
        -ContentType "application/json; charset=utf-8" -Body $mcpBody -TimeoutSec 10 | Out-Null
      Write-Output "已下发：MCP $($s.id)"
    }
  }
} else {
  Write-Output "7/7 未提供 -McpFile，跳过 MCP 下发（可后续在平台界面或再跑本脚本补齐）。"
}

Write-Output "回读校验（平台侧现状）："
$rulesBack = Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/rules?projectId=$Project" -WebSession $session -TimeoutSec 10
if ($rulesBack -isnot [array]) { $rulesBack = @($rulesBack) }
foreach ($r in $rulesBack) {
  $wfCount = ($r.workflowIds | Measure-Object).Count
  Write-Output ("  规则: {0} | {1} | shared: {2} | global: {3} | workflows: {4}" -f $r.id, $r.name, [bool]$r.shared, [bool]$r.global, $wfCount)
}
$skillsBack = Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/skills?projectId=$Project" -WebSession $session -TimeoutSec 10
if ($skillsBack -isnot [array]) { $skillsBack = @($skillsBack) }
foreach ($s in $skillsBack) { Write-Output "  技能: $($s.id) | $($s.name) | shared: $([bool]$s.shared)" }
Write-Output "完成。run 物化时平台把全局规则与已挂载技能注入沙箱内执行器。"
