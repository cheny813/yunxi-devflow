# 运维脚本的契约测试（PowerShell 版）：doctor 列出检查项，
# install-dev 不下载未固定版本的 CBM。
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$script:pass = 0
$script:fail = 0

function Check([string]$Name, [bool]$Ok) {
    if ($Ok) { Write-Output "通过：$Name"; $script:pass++ }
    else { Write-Output "失败：$Name"; $script:fail++ }
}

$doctor = Join-Path $Root 'scripts\doctor.ps1'
if (Test-Path $doctor) {
    $list = (& $doctor -List 2>&1 | Out-String)
    foreach ($item in @('docker','compose','openssl','pinned-versions','docker-socket')) {
        Check "doctor 列出检查项：$item" ($list.Contains($item))
    }
} else {
    Check 'doctor.ps1 存在' $false
}

$install = Join-Path $Root 'scripts\install-dev.ps1'
if (Test-Path $install) {
    $text = Get-Content -LiteralPath $install -Raw -Encoding UTF8
    Check 'install-dev 使用 versions.env 的 CBM 版本' ($text.Contains('CBM_VERSION'))
    Check 'install-dev 插值固定 CBM 版本' ($text.Contains("versions['CBM_VERSION']"))
    Check 'install-dev 固定版本且不管道执行远程脚本' (-not [regex]::IsMatch($text, 'curl|iwr.*\|\s*iex'))
    Check 'install-dev 读取 versions.env 的 CDP 固定版本' ($text.Contains("versions['CHROME_DEVTOOLS_MCP_VERSION']"))
    Check 'install-dev 注册 chrome-devtools MCP' ($text.Contains("'chrome-devtools'") -and $text.Contains('chrome-devtools-mcp@'))
    Check 'install-dev 用 -y 消除 npx 交互' ($text.Contains("'-y'"))
    Check 'install-dev 安装随仓库分发的 chrome-devtools 官方技能' ($text.Contains('assets\vendor\chrome-devtools-mcp'))
    Check 'install-dev 不含 latest' (-not $text.ToLowerInvariant().Contains('latest'))
    Check 'install-dev 无 Read-Host 交互' (-not $text.Contains('Read-Host'))
    # 行为断言跟随 versions.env：只有 test_versions_and_config 固定 pin 值用于漂移检测。
    $cdpVersions = @{}
    foreach ($line in Get-Content -LiteralPath (Join-Path $Root 'versions.env') -Encoding UTF8) {
        if ($line -match '^\s*([A-Z_]+)=(.*)$') { $cdpVersions[$Matches[1]] = $Matches[2].Trim() }
    }
    $expectedEntry = "chrome-devtools-mcp@$($cdpVersions['CHROME_DEVTOOLS_MCP_VERSION'])"
    $cdpSkillNames = @('a11y-debugging', 'chrome-devtools', 'chrome-devtools-cli', 'cookie-debugging',
                       'debug-optimize-lcp', 'inspect-in-devtools', 'memory-leak-debugging', 'troubleshooting')

    # 真实执行：把 MCP 配置与技能目录指向临时位置，验证合并注册与技能复制，
    # 不触碰开发者真实的 %USERPROFILE%\.codebuddy\mcp.json。
    $tmpRoot = Join-Path $Root 'tmp\cdp-install-ps'
    if (Test-Path -LiteralPath $tmpRoot) { Remove-Item -LiteralPath $tmpRoot -Recurse -Force }
    $null = New-Item -ItemType Directory -Force -Path $tmpRoot
    $mcpPath = Join-Path $tmpRoot 'mcp.json'
    $skillsPath = Join-Path $tmpRoot 'skills'
    [IO.File]::WriteAllText($mcpPath, '{"mcpServers":{"existing":{"command":"fake","args":[]}}}', (New-Object Text.UTF8Encoding($false)))
    $oldMcp = $env:CODEBUDDY_MCP_CONFIG
    $oldSkills = $env:CODEBUDDY_SKILLS_DIR
    try {
        $env:CODEBUDDY_MCP_CONFIG = $mcpPath
        $env:CODEBUDDY_SKILLS_DIR = $skillsPath
        $null = & $install 2>&1
        $cfg = Get-Content -LiteralPath $mcpPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Check 'install-dev 合并配置时保留已有 MCP 条目' ($null -ne $cfg.mcpServers.existing)
        Check 'install-dev 注册固定版本 chrome-devtools' ($cfg.mcpServers.'chrome-devtools'.args -contains $expectedEntry)
        Check 'install-dev 让 chrome-devtools 处于启用状态' ($cfg.mcpServers.'chrome-devtools'.disabled -eq $false)
        Check 'install-dev 复制 chrome-devtools 官方技能' (Test-Path -LiteralPath (Join-Path $skillsPath 'chrome-devtools\SKILL.md'))
        Check 'install-dev 复制 a11y-debugging 官方技能' (Test-Path -LiteralPath (Join-Path $skillsPath 'a11y-debugging\SKILL.md'))
        Check 'install-dev 安装全部 8 个官方技能' (@($cdpSkillNames | Where-Object {
            Test-Path -LiteralPath (Join-Path $skillsPath "$_\SKILL.md") -PathType Leaf
        }).Count -eq 8)
        Check 'install-dev 仍复制团队代码图谱技能' (Test-Path -LiteralPath (Join-Path $skillsPath 'codebase-memory-team\SKILL.md'))
        # 对已有完整配置重复运行：内容应字节稳定，不产生重复条目。
        $firstMcp = Get-Content -LiteralPath $mcpPath -Raw -Encoding UTF8
        $null = & $install 2>&1
        $secondMcp = Get-Content -LiteralPath $mcpPath -Raw -Encoding UTF8
        Check 'install-dev 对已有配置重复运行幂等' ($firstMcp -eq $secondMcp)
        # 边界：IDE 首次创建的 mcp.json 可能是空文件。
        [IO.File]::WriteAllText($mcpPath, '', (New-Object Text.UTF8Encoding($false)))
        $null = & $install 2>&1
        $emptyCfg = Get-Content -LiteralPath $mcpPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Check 'install-dev 处理空 mcp.json' ($emptyCfg.mcpServers.'chrome-devtools'.args -contains $expectedEntry)
    } finally {
        if ($null -eq $oldMcp) { Remove-Item Env:\CODEBUDDY_MCP_CONFIG -ErrorAction SilentlyContinue } else { $env:CODEBUDDY_MCP_CONFIG = $oldMcp }
        if ($null -eq $oldSkills) { Remove-Item Env:\CODEBUDDY_SKILLS_DIR -ErrorAction SilentlyContinue } else { $env:CODEBUDDY_SKILLS_DIR = $oldSkills }
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
} else {
    Check 'install-dev.ps1 存在' $false
}

$cbm = Join-Path $Root 'scripts\install-cbm.ps1'
if (Test-Path $cbm) {
    $cbmText = Get-Content -LiteralPath $cbm -Raw -Encoding UTF8
    Check 'install-cbm 使用 versions.env 的 CBM 版本' ($cbmText.Contains("versions['CBM_VERSION']"))
    Check 'install-cbm 使用 v 前缀固定 tag' ($cbmText.Contains('$tag = "v$version"'))
    Check 'install-cbm 把发布资源固定到 tag' ($cbmText.Contains('releases/download/') -and $cbmText.Contains('$tag'))
    Check 'install-cbm 不含 latest' (-not $cbmText.ToLowerInvariant().Contains('latest'))
    Check 'install-cbm 设置 TLS 1.2' ($cbmText.Contains('SecurityProtocol'))
    Check 'install-cbm 下载安装器到文件' ($cbmText.Contains('Invoke-WebRequest') -and $cbmText.Contains('-OutFile'))
    Check 'install-cbm 解除下载文件锁定' ($cbmText.Contains('Unblock-File'))
    Check 'install-cbm 无任何 Read-Host 交互（一键运行）' (-not $cbmText.Contains('Read-Host'))
    Check 'install-cbm 把缓存经回环 URL 传给子进程' ($cbmText.Contains('$env:CBM_DOWNLOAD_URL = "http://127.0.0.1:$port"') -and $cbmText.Contains('-File $installer'))
    Check 'install-cbm 用 curl 断点续传下载发布资源' ($cbmText.Contains('curl.exe -fL --retry') -and $cbmText.Contains('-C -'))
    Check 'install-cbm 定义本机回环文件服务并仅供两个固定文件' ($cbmText.Contains('System.Net.HttpListener') -and $cbmText.Contains("'/__shutdown'") -and $cbmText.Contains("'checksums.txt'"))
    Check 'install-cbm 结束时关闭回环服务' ($cbmText.Contains('Start-Job') -and $cbmText.Contains('Remove-Job $serverJob'))
    Check 'install-cbm 发布资源落到项目缓存目录' ($cbmText.Contains("Join-Path `$downloadDir 'cache'") -and $cbmText.Contains('Save-CachedReleaseFile'))
    Check 'install-cbm 绕过执行策略运行安装器' ($cbmText.Contains('-ExecutionPolicy Bypass'))
    Check 'install-cbm 安装失败时有限重试' ($cbmText.Contains('CBM_INSTALL_ATTEMPTS') -and $cbmText.Contains('for ($attempt'))
    Check 'install-cbm 不弹记事本、下载后直接执行' (-not $cbmText.Contains('notepad'))
    Check 'install-cbm 复用已下载的安装器' ($cbmText.Contains('Test-Path -LiteralPath $installer') -and $cbmText.Contains('直接复用，未重新下载'))
    # AST 提取所有 if 条件并逐个实际求值：
    # Parser 语法检查 + 静态子串都抓不到 "裸命令 -and ..." 这类运行期参数绑定错误，
    # 只有真正执行条件表达式才能暴露；新增复合条件自动纳入本闸门。
    $tokens = $null; $parseErrs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($cbmText, [ref]$tokens, [ref]$parseErrs)
    $ifAsts = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] }, $true)
    $conditions = @()
    foreach ($ifAst in $ifAsts) {
        # PowerShell 5.1 的 IfStatementAst.Clauses 是 Tuple<PipelineBaseAst, StatementBlockAst>，
        # 条件在 Item1（新版为 clause.Condition），故用 Item1 兼容当前版本。
        foreach ($clause in $ifAst.Clauses) {
            $conditionAst = $clause.Item1
            if ($null -ne $conditionAst) { $conditions += $conditionAst.Extent.Text.Trim() }
        }
    }
    Check 'install-cbm 用 AST 提取到 if 条件' ($conditions.Count -gt 0)
    $probeFile = Join-Path $env:TEMP 'cbm-condition-probe.txt'
    [IO.File]::WriteAllText($probeFile, 'probe')
    $line = 'CBM_VERSION=0.13.0'; $version = '0.13.0'; $answer = ''
    $installer = $probeFile; $downloadDir = $env:TEMP; $installDir = $env:TEMP
    $Path = $probeFile; $cacheDir = $env:TEMP; $part = "$probeFile.part"; $Url = 'http://127.0.0.1:1/x'
    $LASTEXITCODE = 0
    $evalFailures = @()
    foreach ($cond in $conditions) {
        try { $null = Invoke-Expression $cond -ErrorAction Stop }
        catch { $evalFailures += "$cond => $($_.Exception.GetType().Name): $($_.Exception.Message)" }
    }
    Remove-Item -LiteralPath $probeFile -Force -ErrorAction SilentlyContinue
    Check "install-cbm 全部 if 条件可求值（$($conditions.Count) 条）" ($evalFailures.Count -eq 0)
    foreach ($failure in $evalFailures) { Write-Output "    求值失败：$failure" }
    Check 'install-cbm 发布资源 URL 由固定 tag 派生' ($cbmText.Contains('releases/download/$tag'))
    Check 'install-cbm 提示版本验证' ($cbmText.Contains('codebase-memory-mcp --version'))
    Check 'install-cbm 不管道执行远程脚本' (-not [regex]::IsMatch($cbmText, 'irm.*\|\s*iex|iwr.*\|\s*iex'))
    Check 'install-cbm 不询问安装目录（直接用默认）' (-not $cbmText.Contains('Read-Host "安装目录'))
    Check 'install-cbm 不询问下载目录（直接用默认）' (-not $cbmText.Contains('Read-Host "下载目录'))
    Check 'install-cbm 把项目内默认安装目录传给上游安装器' ($cbmText.Contains('"--dir=$installDir"'))
    Check 'install-cbm 自动创建下载目录' ($cbmText.Contains('New-Item -ItemType Directory'))
    Check 'install-cbm 用 icacls 加固 ACL（幂等且不需特权）' ($cbmText.Contains('icacls') -and $cbmText.Contains('/inheritance:r'))
    Check 'install-cbm 仅授权当前用户访问安装目录' ($cbmText.Contains('/grant:r') -and $cbmText.Contains(':(OI)(CI)(F)'))
    Check 'install-cbm 不用需特权的 .NET ACL 写法' (-not $cbmText.Contains('SetAccessRuleProtection') -and -not $cbmText.Contains('SetOwner'))
    Check 'install-cbm 默认安装目录在项目 runtime\cbm' ($cbmText.Contains("Join-Path `$Root 'runtime\cbm'"))
    Check 'install-cbm 默认下载目录在项目内' ($cbmText.Contains('runtime\cbm\.downloads'))
    Check 'install-cbm 替换二进制前先清场 CBM 进程与世代锁' ($cbmText.Contains('cbm-stop.ps1'))
} else {
    Check 'install-cbm.ps1 存在' $false
}

# --- cbm-stop：停 CBM 进程并重置机器级世代锁（daemon stop 被活跃客户端拒绝时的清场路径）---
$cbmStop = Join-Path $Root 'scripts\cbm-stop.ps1'
if (Test-Path $cbmStop) {
    $stopText = Get-Content -LiteralPath $cbmStop -Raw -Encoding UTF8
    Check 'cbm-stop 停止 codebase-memory-mcp 进程' ($stopText.Contains('codebase-memory-mcp'))
    Check 'cbm-stop 重置机器级锁目录' ($stopText.Contains('cbm-daemon-'))
    Check 'cbm-stop 支持 -KeepLocks 只停进程' ($stopText.Contains('KeepLocks'))
} else {
    Check 'cbm-stop.ps1 存在' $false
}

# --- provision-server：把团队规则（可选 MCP）幂等预置进平台 ---
$prov = Join-Path $Root 'scripts\provision-server.ps1'
if (Test-Path $prov) {
    $text = Get-Content -LiteralPath $prov -Raw -Encoding UTF8
    Check 'provision-server 密码只从环境变量读取' ($text.Contains('LOOPFORGE_ADMIN_PASSWORD'))
    Check 'provision-server 无交互提示' (-not $text.Contains('Read-Host'))
    Check 'provision-server 绝不回显密码' (-not [regex]::IsMatch($text, 'Write-Output[^\r\n]*\$password'))
    Check 'provision-server 用登录接口获取会话' ($text.Contains('/api/auth/password'))
    Check 'provision-server 登录携带同源 Origin 头' ($text.Contains("'Origin'"))
    Check 'provision-server 预置团队规则到平台' ($text.Contains('/api/rules'))
    Check 'provision-server 规则带共享与项目归属' ($text.Contains('shared') -and $text.Contains('projectId'))
    Check 'provision-server 支持可选下发 MCP 配置' ($text.Contains('/api/mcp-servers'))
    Check 'provision-server 幂等（PUT 覆盖同 ID）' ($text.Contains('-Method Put') -or $text.Contains('"PUT"'))
    Check 'provision-server 先等待平台健康' ($text.Contains('/api/health'))
    Check 'provision-server 写入后回读校验' ($text.Contains('-Method Get') -or $text.Contains('"GET"'))
    Check 'provision-server 下发服务器技能到平台' ($text.Contains('/api/skills'))
    Check 'provision-server 技能默认取 assets/server-skills' ($text.Contains('server-skills'))
    Check 'provision-server 把技能挂到项目角色' ($text.Contains('/api/agents'))
    Check 'provision-server 规则绑定工作流（全局注入）' ($text.Contains('workflowIds'))
    Check 'provision-server 发现工作流' ($text.Contains('/api/workflows'))
    Check 'provision-server 校验技能内容漂移（sha256 对比后重建）' ($text.Contains('sha256') -and $text.Contains('Get-FileHash'))
    Check 'provision-server 漂移时删除旧技能（卸挂→取消共享→删除→重建）' ($text.Contains('api/skills?id='))
    Check 'provision-server 支持可选导入起步 LOOP' ($text.Contains('LoopFile'))
    Check 'provision-server LOOP 导入 create-only（已存在即跳过）' ($text.Contains('create-only'))
    Check 'provision-server 未设置密码时回退到文档默认密码' ($text.Contains('Devflow-Local-2026!x7'))
    Check 'provision-server 已存在角色做能力同步（不覆盖界面 prompt）' ($text.Contains('能力同步'))
} else {
    Check 'provision-server.ps1 存在' $false
}

# --- bootstrap-server：非交互建管理员并串调预置 ---
$boot = Join-Path $Root 'scripts\bootstrap-server.ps1'
if (Test-Path $boot) {
    $btext = Get-Content -LiteralPath $boot -Raw -Encoding UTF8
    Check 'bootstrap-server 密码只从环境变量读取' ($btext.Contains('LOOPFORGE_ADMIN_PASSWORD'))
    Check 'bootstrap-server 无交互提示' (-not $btext.Contains('Read-Host'))
    $wap = Join-Path $Root 'scripts\write-admin-password.sh'
    if (Test-Path $wap) {
        $wtext = Get-Content -LiteralPath $wap -Raw -Encoding UTF8
        Check '密码写入脚本经容器内 loopforge-account 建管理员' ($wtext.Contains('loopforge-account') -and $wtext.Contains('-admin'))
        Check '密码写入脚本经容器 exec 建号（非宿主直连）' ($wtext.Contains('exec -T') -or $wtext.Contains('-T platform'))
        Check 'bootstrap-server 复用统一密码写入脚本' ($btext.Contains('write-admin-password.sh'))
    } else {
        Check 'write-admin-password.sh 存在' $false
    }
    Check 'bootstrap-server 串联 provision-server 完成预置' ($btext.Contains('provision-server'))
    Check 'bootstrap-server 默认导入起步 LOOP' ($btext.Contains('team-delivery.loop.json'))
    Check 'bootstrap-server 默认下发 MCP 清单' ($btext.Contains('assets\mcp\server-mcps.json'))
    Check 'bootstrap-server 未设置密码时回退到文档默认密码' ($btext.Contains('Devflow-Local-2026!x7'))
    Check 'bootstrap-server 轮换后用登录接口自校验密码' ($btext.Contains('/api/auth/password'))
} else {
    Check 'bootstrap-server.ps1 存在' $false
}

# --- devflow 统一入口：分发全部脚本 + 一键初始化/删除 + 交互菜单 ---
$devflow = Join-Path $Root 'scripts\devflow.ps1'
if (Test-Path $devflow) {
    $dtext = Get-Content -LiteralPath $devflow -Raw -Encoding UTF8
    $allNames = $true
    foreach ($s in @('init','teardown','doctor','configure','check-versions','install-dev','install-cbm','cbm-stop','bootstrap-server','provision-server')) {
        if (-not $dtext.Contains($s)) { $allNames = $false }
    }
    Check 'devflow 入口分发 init/teardown 与全部 8 个脚本' $allNames
    Check 'devflow 一键初始化串起五步（版本→自检→env→起平台→资产）' ($dtext.Contains('一键初始化 1/5') -and $dtext.Contains('bootstrap-server.ps1'))
    Check 'devflow 一键删除区分容器移除与数据卷清除（purge 需显式确认）' ($dtext.Contains('--purge-data') -and $dtext.Contains('down -v') -and $dtext.Contains('yes 确认'))
    Check 'devflow 提供交互菜单' ($dtext.Contains('Read-Host'))
    $menuOut = '0' | powershell -File $devflow 2>&1
    Check 'devflow 菜单 0 干净退出' ($LASTEXITCODE -eq 0)
    $null = powershell -File $devflow devflow-no-such-cmd 2>&1
    Check 'devflow 未知子命令显式报错退出' ($LASTEXITCODE -ne 0)
} else {
    Check 'devflow.ps1 存在' $false
}

# --- 服务器端 MCP 清单：默认文件存在且条目形状合法（http 需 url，stdio 需 command）---
$mcpJson = Join-Path $Root 'assets\mcp\server-mcps.json'
$mcpOk = $false
if (Test-Path $mcpJson) {
    try {
        $mcpEntries = @(Get-Content -LiteralPath $mcpJson -Raw -Encoding UTF8 | ConvertFrom-Json)
        $mcpOk = $true
        foreach ($s in $mcpEntries) {
            if (-not $s.id -or -not $s.name) { $mcpOk = $false }
            if ($s.transport -eq 'http' -and $s.url -notmatch '^https?://') { $mcpOk = $false }
            if ($s.transport -ne 'http' -and -not $s.command) { $mcpOk = $false }
        }
    } catch { $mcpOk = $false }
}
Check 'server-mcps.json 为合法 MCP 条目数组' $mcpOk

# --- 起步 LOOP：角色与工作流定义随发行版分发，结构必须可被平台接受 ---
$loopJson = Join-Path $Root 'assets\loops\team-delivery.loop.json'
if (Test-Path $loopJson) {
    $loopDef = Get-Content -LiteralPath $loopJson -Raw -Encoding UTF8 | ConvertFrom-Json
    $roleIds = @($loopDef.roles | ForEach-Object { $_.id })
    $loopOk = ($roleIds.Count -eq 5 -and @($roleIds | Select-Object -Unique).Count -eq 5)
    $nodeIds = @()
    if ($loopOk) {
        $nodeIds = @($loopDef.workflow.nodes | ForEach-Object { $_.id })
        foreach ($n in $loopDef.workflow.nodes) {
            if ($n.type -eq 'agent' -and $roleIds -notcontains $n.agentId) { $loopOk = $false }
            if ($n.rejectTo -and $nodeIds -notcontains $n.rejectTo) { $loopOk = $false }
        }
        foreach ($e in $loopDef.workflow.edges) {
            if ($nodeIds -notcontains $e.source -or $nodeIds -notcontains $e.target) { $loopOk = $false }
        }
        $n6 = $loopDef.workflow.nodes | Where-Object { $_.id -eq 'N6' } | Select-Object -First 1
        if ($null -eq $n6 -or $n6.type -ne 'script' -or $n6.script -notmatch 'exit 1') { $loopOk = $false }
        foreach ($r in $loopDef.roles) { if (-not [bool]$r.PSObject.Properties['knowledgeBase'].Value) { $loopOk = $false } }
        $mcpPlan = @{
            'loop-clarify'   = @('cbm-graph')
            'loop-design'    = @('cbm-graph')
            'loop-implement' = @('cbm-graph','chrome-devtools')
            'loop-review'    = @('cbm-graph','chrome-devtools')
            'loop-report'    = @('cbm-graph')
        }
        foreach ($r in $loopDef.roles) {
            if ($mcpPlan.ContainsKey($r.id)) {
                $got = @($r.mcpServers)
                if ($got.Count -ne $mcpPlan[$r.id].Count) { $loopOk = $false }
                else { foreach ($m in $mcpPlan[$r.id]) { if ($got -notcontains $m) { $loopOk = $false } } }
            } elseif ($r.PSObject.Properties['mcpServers']) { $loopOk = $false }
        }
    }
    Check '起步 LOOP：5 角色、agentId 与 rejectTo/edges 可解析、N6 测试节点 fail-closed 占位' $loopOk
} else {
    Check 'assets\loops\team-delivery.loop.json 存在' $false
}

Write-Output '----'
Write-Output "通过=$($script:pass) 失败=$($script:fail)"
if ($script:fail -eq 0) { exit 0 } else { exit 1 }
