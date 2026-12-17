# 服务器一键初始化：非交互创建（或轮换）管理员，并串调 provision-server 预置资产。
# 管理员密码经容器内 loopforge-account 从标准输入读取——不进命令行历史、不落盘；
# 重复运行本脚本会把管理员密码轮换为本次环境变量里的值（幂等语义）。
param(
  [string]$BaseUrl = "http://127.0.0.1:8090",
  [string]$User = "devflow-admin",
  [Parameter(Mandatory = $true)][string]$Project,
  [string]$ProjectName,
  [string]$McpFile,
  [string]$LoopFile
)

$ErrorActionPreference = "Stop"

# 起步 LOOP 默认随发行版导入（create-only：已存在即跳过）；传 -LoopFile 覆盖。
# 不能写进参数默认值：powershell -File 下求值参数默认时 $PSScriptRoot 尚为空。
if ($LoopFile -eq "") {
  $LoopFile = Join-Path (Split-Path -Parent $PSScriptRoot) "assets\loops\team-delivery.loop.json"
}

# MCP 清单默认取 assets/mcp/server-mcps.json（存在才传，清单为空数组时不下发条目）；
# 显式传 -McpFile 而文件不存在时仍由 provision 报错，不静默跳过。
if ($McpFile -eq "") {
  $defaultMcp = Join-Path (Split-Path -Parent $PSScriptRoot) "assets\mcp\server-mcps.json"
  if (Test-Path -LiteralPath $defaultMcp -PathType Leaf) { $McpFile = $defaultMcp }
}

if (-not $env:LOOPFORGE_ADMIN_PASSWORD) {
    # 未设置时使用文档默认密码（见 docs/server-quickstart.md）。仅限本机/内网试用；
    # 正式环境必须用环境变量覆盖，密码不落盘的原则以环境变量方式继续成立。
    $env:LOOPFORGE_ADMIN_PASSWORD = 'Devflow-Local-2026!x7'
    Write-Output "未设置 LOOPFORGE_ADMIN_PASSWORD，使用文档默认密码（仅限本机试用；正式环境请用环境变量覆盖）。"
} else {
    # 写入端透明化：控制台残留的旧环境变量是"轮换成功但登录被拒"的最常见来源，
    # 显式告知本次将以该值为准（只报长度与是否等于文档默认值，不回显内容），
    # 避免误以为脚本用了默认密码。
    $isDefault = $env:LOOPFORGE_ADMIN_PASSWORD -ceq 'Devflow-Local-2026!x7'
    Write-Output "已从环境变量读取 LOOPFORGE_ADMIN_PASSWORD（$($env:LOOPFORGE_ADMIN_PASSWORD.Length) 字符，$(if ($isDefault) { '与文档默认密码一致' } else { '与文档默认密码不一致' })），本次把管理员密码轮换为该值。"
}

# 写入与校验统一使用去除结尾 CR/LF 后的同一值：loopforge-account 会对结尾的
# LF/CR 各剥一次，环境变量若以回车/换行结尾（控制台复制粘贴常见），不去除会
# 造成"落库值 ≠ 校验值"的自相矛盾失败。回写环境变量，让串调的 provision-server
# 子进程继承的也是归一后的值。
$adminPassword = $env:LOOPFORGE_ADMIN_PASSWORD.TrimEnd("`r", "`n")
$env:LOOPFORGE_ADMIN_PASSWORD = $adminPassword

# 1/2 等待平台健康。
$ready = $false
for ($i = 0; $i -lt 60; $i++) {
  try {
    Invoke-RestMethod -Method Get -Uri "$BaseUrl/api/health?ready=1" -TimeoutSec 3 | Out-Null
    $ready = $true
    break
  } catch { Start-Sleep -Seconds 1 }
}
if (-not $ready) { Write-Error "平台 $BaseUrl 未就绪（/api/health 60 秒内未通过）。" }
Write-Output "1/2 平台就绪：$BaseUrl"

# 2/2 经容器内 loopforge-account 创建（或轮换）管理员：密码以 UTF-8 字节直写子进程
# stdin（显式换行收尾），不经 $OutputEncoding / 控制台代码页——GBK 控制台、残留
# 环境变量里的非 ASCII 密码下字节都恒定。密码不出现在进程参数与命令行历史里。
# 账号已存在时等价于把密码对齐到本次环境变量。
$root = Split-Path -Parent $PSScriptRoot
if ($adminPassword -notmatch '^[\x21-\x7E]+$') {
    Write-Warning "LOOPFORGE_ADMIN_PASSWORD 含不可见/空白/非 ASCII 字符；若非有意为之，请清除该环境变量后重跑。"
}

# 写入路径（优先 bash 管道）：经 Git Bash 以管道把密码喂给 docker exec 的 stdin——
# bash 管道对字节精确转发，且在本机多次实证可靠（含在 PowerShell 写入通道失灵后
# 修复现场）。密码经环境变量传给 bash 子进程（不进参数、不落盘、不回显）。
# 找不到 Git Bash 时，退回 System.Diagnostics.Process 的 UTF-8 字节直写：显式换行
# 收尾，不经控制台代码页，GBK 控制台与非 ASCII 密码下字节同样恒定。
# $purpose 仅用于失败提示定位。
function Resolve-DevflowBash {
    # 定位 Git Bash，按可靠性排序，不写死任何机器特定盘符：
    # ① 环境变量 DEVFLOW_BASH 显式指向 bash.exe（部署环境自定路径时的覆盖口）；
    # ② PATH 上的 bash.exe（排除 System32 下指向 WSL 的 bash.exe）；
    # ③ Git for Windows 安装注册表 InstallPath（HKLM/HKCU）；
    # ④ PATH 上 git.exe 所在安装根推导（<Git根>\cmd\git.exe → <Git根>\bin\bash.exe）；
    # ⑤ 安装器默认位置兜底。
    $envPath = $env:DEVFLOW_BASH
    if ($envPath -and (Test-Path -LiteralPath $envPath -PathType Leaf)) { return $envPath }
    $cmd = Get-Command bash.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -notlike '*System32*' } | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    foreach ($key in @('HKLM:\SOFTWARE\GitForWindows', 'HKCU:\SOFTWARE\GitForWindows')) {
        try {
            $install = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).InstallPath
            if ($install) {
                foreach ($rel in @('bin\bash.exe', 'usr\bin\bash.exe')) {
                    $candidate = Join-Path $install $rel
                    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
                }
            }
        } catch { }
    }
    $git = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($git) {
        $gitRoot = Split-Path -Parent (Split-Path -Parent $git.Source)
        foreach ($rel in @('bin\bash.exe', 'usr\bin\bash.exe')) {
            $candidate = Join-Path $gitRoot $rel
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
        }
    }
    # ⑤ 安装器默认位置兜底（从 ProgramFiles 环境变量派生，不写死盘符；装在
    #    非默认位置的安装由 ③④ 覆盖）。
    $defaults = @()
    if ($env:ProgramFiles) {
        $defaults += (Join-Path $env:ProgramFiles 'Git\bin\bash.exe')
        $defaults += (Join-Path $env:ProgramFiles 'Git\usr\bin\bash.exe')
    }
    $pf86 = ${env:ProgramFiles(x86)}
    if ($pf86) { $defaults += (Join-Path $pf86 'Git\bin\bash.exe') }
    foreach ($candidate in $defaults) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $null
}

function Write-AdminPassword([string]$pw, [string]$purpose) {
    # bash 管道从环境变量读密码，故把待写值同步进本进程环境（nonce 自诊断的临时值
    # 也会经"诊断后恢复"写回目标值）。不落盘、不进 argv。
    $env:LOOPFORGE_ADMIN_PASSWORD = $pw
    $bashExe = Resolve-DevflowBash
    # 裸 usr\bin\bash.exe 继承的 PATH 可能缺 /usr/bin（其所在目录不在 PATH 时），
    # 依赖 /usr/bin/env 的调用链会报 No such file or directory；换成同安装的
    # bin\bash.exe 包装器（自带完整 MSYS PATH）。
    if ($bashExe -and $bashExe -like '*\usr\bin\bash.exe') {
        $wrapper = $bashExe -replace '\\usr\\bin\\bash\.exe$', '\bin\bash.exe'
        if (Test-Path -LiteralPath $wrapper -PathType Leaf) { $bashExe = $wrapper }
    }
    if ($bashExe) {
        # 经脚本文件调用（write-admin-password.sh，密码写入的唯一实现）：不能用
        # bash -c 传脚本字符串——PS 5.1 向原生程序传含双引号的参数会剥掉引号，
        # 脚本被剥壳损坏后 loopforge-account 可能收到空输入且 exit 0。
        & $bashExe (Join-Path $PSScriptRoot 'write-admin-password.sh') $root $User
        if ($LASTEXITCODE -ne 0) {
            Write-Error "loopforge-account 写入管理员密码失败（$purpose，经 bash 管道，exit $LASTEXITCODE）。"
        }
        return
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'docker'
    $psi.Arguments = "compose --project-directory `"$root`" --profile platform exec -T platform /app/bin/loopforge-account -user $User -admin"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.WorkingDirectory = $root
    $proc = [System.Diagnostics.Process]::Start($psi)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($pw + "`n")
    $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $proc.StandardInput.BaseStream.Dispose()
    $out = $proc.StandardOutput.ReadToEnd()
    $err = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    if ($proc.ExitCode -ne 0) {
        Write-Error "loopforge-account 写入管理员密码失败（$purpose，exit $($proc.ExitCode)）：$(($err + $out).Trim())"
    }
}

# 登录探测：返回 HTTP 状态码字符串（"200"/"401"/"429"/...，请求层异常为 "ERR"）。
function Get-LoginStatus([string]$pw) {
    try {
      $json = @{ login = $User; password = $pw } | ConvertTo-Json
      $b = [System.Text.Encoding]::UTF8.GetBytes($json)
      Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/auth/password" -Headers @{ 'Origin' = $BaseUrl } `
        -ContentType "application/json" -Body $b -TimeoutSec 10 | Out-Null
      return "200"
    } catch {
      try { return [string][int]$_.Exception.Response.StatusCode } catch { return "ERR" }
    }
}

Write-AdminPassword $adminPassword "本次轮换"

# 写后即验：用同一密码走登录接口自校验（请求体为 UTF-8 字节，不经 PS 字符串编码），
# 把"轮换成功但密码写坏"变成显式失败。失败时做两级自诊断：
# ① 对比探测：分别用"本次密码"与"文档默认密码"各试一次，区分"值不一致"与"值一致仍被拒"；
# ② nonce 往返：用同一写入路径写一个随机密码再用它登录——200 证明 stdin 写入路径与
#    登录链路都完好，本次 401 属平台状态类瞬时问题，按本次密码重写复验通过即自愈；
#    401 则证明写入路径在当前控制台环境真的写坏字节，附全部探测结果供定位。
$verifyStatus = Get-LoginStatus $adminPassword
if ($verifyStatus -ne '200') {
  if ($verifyStatus -eq '429') {
    Write-Error "管理员密码自校验失败（HTTP 429）：登录尝试限流（每 IP 每分钟 10 次），等一分钟再跑即可。"
  }
  $probeSet = Get-LoginStatus $adminPassword
  $probeDefault = Get-LoginStatus 'Devflow-Local-2026!x7'
  if ($probeSet -eq '429' -or $probeDefault -eq '429') {
    Write-Error "自校验失败且对比探测触发登录限流（HTTP 429，每 IP 每分钟 10 次），等一分钟再跑即可。"
  }
  $chars = [char[]]((48..57) + (65..90) + (97..122))
  $nonce = -join (1..32 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
  try {
    Write-AdminPassword $nonce "nonce 自诊断"
    $probeNonce = Get-LoginStatus $nonce
  } finally {
    # 无论诊断走向如何，先把管理员密码恢复为本次目标值，不让平台停留在随机密码状态。
    Write-AdminPassword $adminPassword "诊断后恢复"
  }
  if ($probeNonce -eq '200') {
    $reverify = Get-LoginStatus $adminPassword
    if ($reverify -eq '200') {
      Write-Warning "自校验曾失败（HTTP $verifyStatus；本次密码探测 HTTP $probeSet，默认密码探测 HTTP $probeDefault），但 nonce 往返自诊断通过且按本次密码重写后登录 200：判定为平台状态类瞬时问题，已自愈，继续后续预置。"
    } else {
      Write-Error "管理员密码自校验失败：nonce 往返证明写入路径正常（nonce 登录 HTTP $probeNonce），但按本次密码重写后登录仍为 HTTP $reverify（本次密码首次探测 HTTP $probeSet，默认密码 HTTP $probeDefault）。请清除 LOOPFORGE_ADMIN_PASSWORD（Remove-Item Env:LOOPFORGE_ADMIN_PASSWORD）后重跑。"
    }
  } else {
    Write-Error "管理员密码自校验失败且写入路径异常：本次密码探测 HTTP $probeSet，默认密码探测 HTTP $probeDefault，nonce 往返探测 HTTP $probeNonce——nonce 也登录失败说明同一 stdin 写入路径在当前控制台环境写坏了字节。请清除 LOOPFORGE_ADMIN_PASSWORD（Remove-Item Env:LOOPFORGE_ADMIN_PASSWORD）后重跑；仍失败请在用户自己的终端直接执行本脚本。"
  }
}
Write-Output "1/2 管理员已就绪：$User"

# 串调预置脚本：起步 LOOP（create-only）、规则（含工作流全局绑定）、服务器技能、可选 MCP。
$provArgs = @{ BaseUrl = $BaseUrl; User = $User; Project = $Project }
if ($ProjectName -ne "") { $provArgs.ProjectName = $ProjectName }
if ($McpFile -ne "") { $provArgs.McpFile = $McpFile }
if ($LoopFile -ne "" -and (Test-Path -LiteralPath $LoopFile -PathType Leaf)) { $provArgs.LoopFile = $LoopFile }
& (Join-Path $PSScriptRoot "provision-server.ps1") @provArgs
