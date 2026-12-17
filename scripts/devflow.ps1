# 统一脚本入口：子命令直达，或不带参数进入交互菜单选择底层脚本。
# 子命令模式：devflow.ps1 <子命令> [透传参数...]——无交互，适合脚本/CI 串调。
# 菜单模式：devflow.ps1——列菜单选数字，执行后回到菜单，0 退出；
# 菜单项执行失败不退出菜单（打印退出码继续），便于连续操作。
# 入口只做分发：不改参数、不吞输出、不重复实现任何行为；行为契约见 docs/scripts.md。
# 本脚本是给人用的交互入口，"无交互提示"验收清单仅约束被串调的底层自动化脚本；
# 子命令模式本身仍无交互。
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest)

$ErrorActionPreference = "Stop"

$names = @('init','teardown','doctor','configure','check-versions','install-dev','install-cbm','cbm-stop','bootstrap-server','provision-server')
$descriptions = @{
    'init'             = '一键初始化（从零到平台可用：版本校验 → 自检 → .env → 起平台 → 账号与资产）'
    'teardown'         = '一键删除（移除平台容器；--purge-data 连数据卷一起删，破坏性）'
    'doctor'           = '环境自检（依赖与版本漂移）'
    'configure'        = '生成 .env（首次部署/轮换密钥）'
    'check-versions'   = '版本钉扎校验'
    'install-dev'      = '本机安装 chrome-devtools MCP + 官方技能'
    'install-cbm'      = '安装固定版本 CBM'
    'cbm-stop'         = '停止 CBM 进程并重置世代锁'
    'bootstrap-server' = '服务器一键初始化（管理员 + 预置资产）'
    'provision-server' = '预置 LOOP/规则/技能/MCP 到平台'
}

function Write-Usage {
    Write-Output "用法: devflow.ps1 <子命令> [透传参数...]"
    Write-Output "子命令: $($names -join ' ')（不带子命令则进入交互菜单）"
    Write-Output "  init     = $($descriptions['init'])"
    Write-Output "  teardown = $($descriptions['teardown'])"
}

function Invoke-Entry([string]$Name, [string[]]$PassArgs) {
    # 经子进程 powershell -File 分发：参数解析语义与用户直接运行该脚本完全一致
    # （直接 & 调用时数组 splat 里的 "-Name" 元素不会按 参数名+值 绑定，具名参数会丢）。
    & powershell -File (Join-Path $PSScriptRoot "$Name.ps1") @PassArgs
    if ($LASTEXITCODE -ne 0 -and $null -ne $LASTEXITCODE) {
        Write-Output "（$Name 退出码 $LASTEXITCODE，回到菜单。）"
    }
}

# 一键初始化：按依赖顺序串起首次部署全流程；任何一步失败立即中止并指出卡在哪步。
# 失败语义：菜单模式回菜单；子命令模式以非 0 退出（$script:InitFailed 由调用方裁决）。
# 分发一律经子进程 powershell -File：参数解析语义与直接运行脚本一致；docker compose
# 的 stderr 进度在 EAP=Stop 下会成为 NativeCommandError 记录，该步局部放宽为 Continue。
function Invoke-InitAll([string[]]$BootstrapArgs) {
    $script:InitFailed = $false
    Write-Output "=== 一键初始化 1/5：版本钉扎校验 ==="
    & (Join-Path $PSScriptRoot 'check-versions.ps1')
    if ($LASTEXITCODE -ne 0) { Write-Output "check-versions 失败，中止（对照 versions.env 与 compose.yaml）。"; $script:InitFailed = $true; return }
    Write-Output "=== 一键初始化 2/5：环境自检 ==="
    & (Join-Path $PSScriptRoot 'doctor.ps1')
    if ($LASTEXITCODE -ne 0) { Write-Output "doctor 失败，中止（按 doctor 输出补齐依赖）。"; $script:InitFailed = $true; return }
    Write-Output "=== 一键初始化 3/5：生成 .env ==="
    & (Join-Path $PSScriptRoot 'configure.ps1')
    if ($LASTEXITCODE -ne 0) { Write-Output "configure 失败，中止。"; $script:InitFailed = $true; return }
    Write-Output "=== 一键初始化 4/5：启动平台（拉取镜像可能耗时数分钟）==="
    $root = Split-Path -Parent $PSScriptRoot
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    Push-Location $root
    try { docker compose --profile platform up -d } finally { Pop-Location; $ErrorActionPreference = $prevEap }
    if ($LASTEXITCODE -ne 0) { Write-Output "docker compose up 失败，中止。"; $script:InitFailed = $true; return }
    Write-Output "=== 一键初始化 5/5：管理员与预置资产（等平台健康后执行）==="
    if ($BootstrapArgs.Count -gt 0) {
        & powershell -File (Join-Path $PSScriptRoot 'bootstrap-server.ps1') @BootstrapArgs
    } else {
        $project = Read-Host "项目 ID [devflow-team]"
        if (-not $project) { $project = 'devflow-team' }
        & powershell -File (Join-Path $PSScriptRoot 'bootstrap-server.ps1') -Project $project
    }
    if ($LASTEXITCODE -ne 0 -and $null -ne $LASTEXITCODE) { $script:InitFailed = $true }
}

# 一键删除：teardown 移除平台容器与网络，数据卷与 .env 保留（重跑 init 即恢复）；
# -PurgeData 额外删除 Docker 命名卷（mysql 数据库、平台数据，破坏性）。宿主侧
# 两处数据（.env 密钥、LOOPFORGE_DATA_DIR 数据目录）不自动删除，只打印路径提示。
# purge 属破坏性操作：调用方须先取得用户显式确认（菜单模式内置确认）。
function Invoke-Teardown([bool]$Purge) {
    $root = Split-Path -Parent $PSScriptRoot
    if (-not (Test-Path (Join-Path $root '.env'))) {
        Write-Output "未发现 .env（可能尚未部署过）。如需清理残留容器，请手动执行：docker compose --profile platform down"
        $script:TeardownFailed = $true
        return
    }
    if ($Purge) {
        Write-Output "=== 一键删除（含数据）：移除容器与全部数据卷 ==="
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        Push-Location $root
        try { docker compose --profile platform down -v } finally { Pop-Location; $ErrorActionPreference = $prevEap }
        if ($LASTEXITCODE -ne 0) { Write-Output "docker compose down 失败。"; $script:TeardownFailed = $true; return }
        Write-Output "已移除容器与数据卷。宿主侧两处数据未自动删除，如需彻底清理请手动处理："
        Write-Output "  - $(Join-Path $root '.env')（密钥文件）"
        Write-Output "  - .env 里 LOOPFORGE_DATA_DIR 指向的数据目录（工作区/会话文件）"
    } else {
        Write-Output "=== 一键删除：停止并移除容器（数据卷与 .env 保留，重跑 init 即恢复）==="
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        Push-Location $root
        try { docker compose --profile platform down } finally { Pop-Location; $ErrorActionPreference = $prevEap }
        if ($LASTEXITCODE -ne 0) { Write-Output "docker compose down 失败。"; $script:TeardownFailed = $true }
    }
}

if ($Rest.Count -gt 0) {
    $cmd = $Rest[0]
    $rest2 = if ($Rest.Count -gt 1) { $Rest[1..($Rest.Count - 1)] } else { @() }
    if ($cmd -eq 'init') {
        Invoke-InitAll $rest2
        if ($script:InitFailed) { exit 1 }
    } elseif ($cmd -eq 'teardown') {
        Invoke-Teardown ($rest2 -contains '--purge-data')
        if ($script:TeardownFailed) { exit 1 }
    } elseif ($names -contains $cmd) {
        Invoke-Entry $cmd $rest2
    } elseif ($cmd -in @('help','-h','--help')) {
        Write-Usage
    } else {
        Write-Output "未知子命令：$cmd"
        Write-Usage
        exit 1
    }
    return
}

while ($true) {
    Write-Output ""
    Write-Output "yunxi-devflow 脚本入口"
    $i = 1
    foreach ($n in @('doctor','configure','check-versions','install-dev','install-cbm','cbm-stop','bootstrap-server','provision-server')) {
        Write-Output ("  {0}) {1,-19} {2}" -f $i, $n, $descriptions[$n])
        $i++
    }
    Write-Output ("  9) {0,-19} {1}" -f '一键初始化', $descriptions['init'])
    Write-Output ("  10) {0,-18} {1}" -f '一键删除', $descriptions['teardown'])
    Write-Output "  0) 退出"
    $sel = Read-Host "选择"
    switch ($sel) {
        '0' { return }
        '1' { Invoke-Entry 'doctor' @() }
        '2' { Invoke-Entry 'configure' @() }
        '3' { Invoke-Entry 'check-versions' @() }
        '4' { Invoke-Entry 'install-dev' @() }
        '5' { Invoke-Entry 'install-cbm' @() }
        '6' { Invoke-Entry 'cbm-stop' @() }
        '7' { Invoke-Entry 'bootstrap-server' @() }
        '8' { Invoke-Entry 'provision-server' @() }
        '9' { Invoke-InitAll @() }
        '10' {
            $level = Read-Host "删除级别 a) 仅移除容器（数据保留，可恢复） b) 连数据卷一起删（破坏性） [a/b]"
            switch ($level) {
                'a' { Invoke-Teardown $false }
                'b' {
                    $conf = Read-Host "将删除全部平台数据（数据库/凭据/平台元数据），输入 yes 确认"
                    if ($conf -eq 'yes') { Invoke-Teardown $true } else { Write-Output "已取消。" }
                }
                default { Write-Output "无效选择：$level" }
            }
        }
        '' { }
        default { Write-Output "无效选择：$sel" }
    }
}
