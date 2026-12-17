# 配置开发机：接通 CodeBuddy 的 MCP 配置，复制团队资产与随仓库分发的官方技能。
# codebase-memory-mcp 由 install-cbm.ps1 单独安装；本脚本只注册 chrome-devtools MCP。
# 刻意避免把远程脚本通过管道执行；所有资产都来自本仓库或固定版本的官方包。
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot

$versions = @{}
foreach ($line in Get-Content -LiteralPath (Join-Path $Root 'versions.env') -Encoding UTF8) {
    if ($line -match '^\s*([A-Z_]+)=(.*)$') { $versions[$Matches[1]] = $Matches[2].Trim() }
}
$cbmVer = $versions['CBM_VERSION']
$cdpVer = $versions['CHROME_DEVTOOLS_MCP_VERSION']
if (-not $cdpVer) { throw 'versions.env 缺少 CHROME_DEVTOOLS_MCP_VERSION，无法注册 chrome-devtools MCP。' }

Write-Output "codebase-memory-mcp 固定版本：$cbmVer（安装见 install-cbm.ps1）"
Write-Output "chrome-devtools-mcp 固定版本：$cdpVer"
Write-Output '本脚本只注册固定版本的 npx 启动命令，不下载或审阅远程安装器。'
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw '未找到 node；chrome-devtools MCP 需要 Node.js 20.19+。'
}

# 把 chrome-devtools MCP 合并进 CodeBuddy 用户级配置，而不是覆盖整份文件：
# 同事可能已在 mcp.json 里配置了其它服务器，重复运行本脚本应幂等更新固定版本。
$mcpConfig = if ($env:CODEBUDDY_MCP_CONFIG) { $env:CODEBUDDY_MCP_CONFIG }
             else { Join-Path $HOME '.codebuddy\mcp.json' }
$null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $mcpConfig)
if (Test-Path -LiteralPath $mcpConfig -PathType Leaf) {
    $mcpJson = Get-Content -LiteralPath $mcpConfig -Raw -Encoding UTF8 | ConvertFrom-Json
} else {
    $mcpJson = $null
}
if (-not $mcpJson) { $mcpJson = [PSCustomObject]@{ mcpServers = [PSCustomObject]@{} } }
if ($null -eq $mcpJson.mcpServers) {
    $mcpJson | Add-Member -NotePropertyName 'mcpServers' -NotePropertyValue ([PSCustomObject]@{}) -Force
}
$cdpEntry = [PSCustomObject]@{
    type     = 'stdio'
    command  = 'npx'
    args     = @('-y', "chrome-devtools-mcp@$cdpVer")
    disabled = $false
}
$mcpJson.mcpServers | Add-Member -NotePropertyName 'chrome-devtools' -NotePropertyValue $cdpEntry -Force
$mcpText = $mcpJson | ConvertTo-Json -Depth 20
[IO.File]::WriteAllText($mcpConfig, $mcpText + [Environment]::NewLine, (New-Object Text.UTF8Encoding($false)))
Write-Output "chrome-devtools MCP 已注册（npx -y chrome-devtools-mcp@$cdpVer）：$mcpConfig"

# 把团队资产与官方 chrome-devtools 技能复制到用户的 CodeBuddy 技能目录。
# 发行版只管辖下列自有命名的技能；同名目标已存在时显式告知将更新，不做静默覆盖。
# 约定：进入 assets/ 的技能必须使用发行版自有命名，避开社区/个人技能的常见名称，
# 否则 install-dev 会覆盖使用者已有的同名技能。
$skillsTarget = if ($env:CODEBUDDY_SKILLS_DIR) { $env:CODEBUDDY_SKILLS_DIR }
                else { Join-Path $HOME '.codebuddy\skills' }
$dest = Join-Path $skillsTarget 'codebase-memory-team'
if (Test-Path -LiteralPath $dest) {
    Write-Output "检测到已存在的 codebase-memory-team，将更新为随仓库分发的版本（该名称由发行版管辖）。"
}
$null = New-Item -ItemType Directory -Force -Path $dest
Copy-Item -Path (Join-Path $Root 'assets\skills\codebase-memory-team\*') -Destination $dest -Recurse -Force
Write-Output "团队技能已安装到 $dest"

$cdpSkillsSource = Join-Path $Root 'assets\vendor\chrome-devtools-mcp'
$officialSkills = @(Get-ChildItem -LiteralPath $cdpSkillsSource -Directory | Where-Object {
    Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') -PathType Leaf
})
foreach ($skillDir in $officialSkills) {
    $skillDest = Join-Path $skillsTarget $skillDir.Name
    if (Test-Path -LiteralPath $skillDest) {
        Write-Output "检测到已存在的 $($skillDir.Name)，将更新为官方包随附版本（该名称由发行版管辖）。"
    }
    $null = New-Item -ItemType Directory -Force -Path $skillDest
    Copy-Item -Path (Join-Path $skillDir.FullName '*') -Destination $skillDest -Recurse -Force
}
Write-Output "chrome-devtools 官方技能已安装到 $skillsTarget（共 $($officialSkills.Count) 个）。"
Write-Output 'chrome-devtools MCP 需要本机 Node.js 20.19+；首次连接时由 npx 下载固定版本。'

Write-Output "LOOP 资产位于：$Root\assets\loops"
Write-Output "规则资产位于：$Root\assets\rules"
