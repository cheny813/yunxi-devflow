# 一键安装固定版本的 codebase-memory-mcp：下载官方安装器后直接执行，无需任何交互。
# 安装到项目内 runtime\cbm；所有版本来自 versions.env。
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 默认的 TLS 协议无法连接部分 GitHub 端点。
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root = Split-Path -Parent $PSScriptRoot

$versions = @{}
foreach ($line in Get-Content -LiteralPath (Join-Path $Root 'versions.env') -Encoding UTF8) {
    if ($line -match '^\s*([A-Z_]+)=(.*)$') { $versions[$Matches[1]] = $Matches[2].Trim() }
}
$version = $versions['CBM_VERSION']
if (-not $version) { throw 'versions.env 缺少 CBM_VERSION，无法安装。' }

$installDir = Join-Path $Root 'runtime\cbm'

# CBM 安装器拒绝跨账户可写目录。项目目录通常从盘符继承 Authenticated Users 等
# 宽松 ACL，故安装前先建目录再断开继承、只授权当前用户。
# 用 icacls 而非 .NET Set-Acl：PowerShell 5.1 的 Set-Acl 写回会要求 SeSecurityPrivilege，
# 重复加固会失败；icacls 幂等、不触发该特权，且断开继承后 ACE 不累积。
try {
    if (-not (Test-Path -LiteralPath $installDir -PathType Container)) {
        New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    }
    $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    & icacls $installDir /inheritance:r 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls /inheritance:r 失败，退出码 $LASTEXITCODE" }
    & icacls $installDir /grant:r "${currentUser}:(OI)(CI)(F)" 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls /grant:r 失败，退出码 $LASTEXITCODE" }
    Write-Output "已加固安装目录权限（仅当前用户可写）：$installDir"
} catch {
    throw "无法加固安装目录 ACL，CBM 会拒绝在不安全目录安装：$($_.Exception.Message)"
}

$downloadDir = Join-Path $Root 'runtime\cbm\.downloads'
if (-not (Test-Path -LiteralPath $downloadDir -PathType Container)) {
    New-Item -ItemType Directory -Path $downloadDir -Force | Out-Null
}

$tag = "v$version"
$base = "https://github.com/DeusData/codebase-memory-mcp/releases/download/$tag"
$installerUrl = "https://raw.githubusercontent.com/DeusData/codebase-memory-mcp/$tag/install.ps1"
$installer = Join-Path $downloadDir "codebase-memory-mcp-install-$tag.ps1"

Write-Output "将安装 codebase-memory-mcp $version（安装器与发布资源都固定到 $tag）。"
Write-Output "安装目录：$installDir"
Write-Output "下载目录：$downloadDir"
Write-Output "步骤 1/5：准备官方安装器：$installer"
if ((Test-Path -LiteralPath $installer -PathType Leaf) -and (Get-Item -LiteralPath $installer).Length -gt 0) {
    Write-Output "已存在同版本安装器，直接复用，未重新下载。"
} else {
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $installerUrl -OutFile $installer
}
Write-Output "步骤 2/5：官方安装器已就绪，解除 Windows 下载锁定：$installer（如需审阅可自行打开该文件）。"
Unblock-File -LiteralPath $installer

# 发布资源预取到项目内缓存后经本机回环交给安装器：
# 官方安装器用单次 HttpClient 流从 GitHub 拉取约 50MB，跨地域链路上会长时间没有进度、
# 又不能断点续传，表现为"卡在下载"。这里改用 curl 断点续传 + 有限重试把资源落到缓存，
# 再由本机回环 HTTP 提供给安装器；解压、SHA-256 校验与注册仍全部由官方安装器完成。
function Save-CachedReleaseFile {
    param([string]$Url, [string]$Path, [string]$Label)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        Write-Output "已缓存 $Label，跳过下载：$Path"
        return
    }
    Write-Output "下载 $Label（断点续传、失败自动重试）：$Url"
    $part = "$Path.part"
    & curl.exe -fL --retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 30 -C - -o $part $Url
    if ($LASTEXITCODE -ne 0) { throw "下载 $Label 失败（curl 退出码 $LASTEXITCODE）。" }
    Move-Item -LiteralPath $part -Destination $Path -Force
}

$cacheDir = Join-Path $downloadDir 'cache'
if (-not (Test-Path -LiteralPath $cacheDir -PathType Container)) {
    New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
}
try {
    $osArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
    $arch = if ($osArch -eq 'Arm64') { 'arm64' } else { 'amd64' }
} catch {
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'amd64' }
}
$archiveName = "codebase-memory-mcp-windows-$arch.zip"
Write-Output "步骤 3/5：缓存发布资源到 $cacheDir"
Save-CachedReleaseFile "$base/checksums.txt" (Join-Path $cacheDir 'checksums.txt') 'checksums.txt'
Save-CachedReleaseFile "$base/$archiveName" (Join-Path $cacheDir $archiveName) $archiveName

# 选一个本机空闲端口，用后台 PowerShell 作业提供仅含上述两个文件的只读回环服务。
$portProbe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$portProbe.Start()
$port = $portProbe.LocalEndpoint.Port
$portProbe.Stop()

$serverCode = @'
param($p, $r)
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$p/")
$listener.Start()
try {
    while ($listener.IsListening) {
        $ctx = $listener.GetContext()
        $name = [System.IO.Path]::GetFileName($ctx.Request.Url.AbsolutePath)
        try {
            if ($ctx.Request.Url.AbsolutePath -eq '/__shutdown') {
                $ctx.Response.StatusCode = 200
                $ctx.Response.Close()
                break
            }
            $file = Join-Path $r $name
            if ($name -in @('checksums.txt', 'codebase-memory-mcp-windows-amd64.zip', 'codebase-memory-mcp-windows-arm64.zip') -and
                (Test-Path -LiteralPath $file -PathType Leaf)) {
                $bytes = [System.IO.File]::ReadAllBytes($file)
                $ctx.Response.ContentLength64 = $bytes.Length
                $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                $ctx.Response.StatusCode = 200
            } else {
                $ctx.Response.StatusCode = 404
            }
        } catch {
            $ctx.Response.StatusCode = 500
        } finally {
            $ctx.Response.Close()
        }
    }
} finally {
    $listener.Stop()
    $listener.Close()
}
'@
$serverJob = Start-Job -ArgumentList $port, $cacheDir -ScriptBlock ([scriptblock]::Create($serverCode))

$serverReady = $false
$deadline = (Get-Date).AddSeconds(15)
while ((Get-Date) -lt $deadline) {
    $probe = New-Object System.Net.Sockets.TcpClient
    try {
        $probe.Connect('127.0.0.1', $port)
        $serverReady = $true
        $probe.Close()
        break
    } catch {
        $probe.Close()
        Start-Sleep -Milliseconds 150
    }
}
if (-not $serverReady) {
    Stop-Job $serverJob -ErrorAction SilentlyContinue
    Remove-Job $serverJob -Force -ErrorAction SilentlyContinue
    throw '本机回环文件服务未能启动，无法从缓存安装。'
}
Write-Output "步骤 4/5：本机回环文件服务已就绪（端口 $port）。"

Write-Output "步骤 5/5：停掉可能持有旧构建世代锁的 CBM 进程（不清场则新二进制会被 exact-build admission 拒绝接入）。"
& (Join-Path $PSScriptRoot 'cbm-stop.ps1')

Write-Output "步骤 5/5：运行官方安装器；它会自动校验 SHA-256 并注册 MCP。"
$env:CBM_DOWNLOAD_URL = "http://127.0.0.1:$port"
$ProgressPreference = 'SilentlyContinue'
# 上游安装器的发布包下载为单次尝试、无重试，跨地域网络抖动会导致偶发失败；
# 这里做有限重试吸收瞬时故障。每次尝试都是完整安装，失败不留下半成品。
$CBM_INSTALL_ATTEMPTS = 3
try {
    for ($attempt = 1; $attempt -le $CBM_INSTALL_ATTEMPTS; $attempt++) {
        if ($attempt -gt 1) { Write-Output "第 $attempt 次尝试安装..." }
        & powershell -NoProfile -ExecutionPolicy Bypass -File $installer "--dir=$installDir"
        if ($LASTEXITCODE -eq 0) { break }
        if ($attempt -eq $CBM_INSTALL_ATTEMPTS) {
            throw "安装器失败，已重试 $CBM_INSTALL_ATTEMPTS 次，最后退出码 $LASTEXITCODE"
        }
        Write-Output "安装失败（退出码 $LASTEXITCODE），稍后重试。"
        Start-Sleep -Seconds 3
    }
} finally {
    & curl.exe -s "http://127.0.0.1:$port/__shutdown" | Out-Null
    $serverJob | Wait-Job -Timeout 10 | Out-Null
    Remove-Job $serverJob -Force -ErrorAction SilentlyContinue
}

Write-Output "安装完成。请打开新终端运行：codebase-memory-mcp --version"
Write-Output "输出应对应 $version；随后重启 IDE/Agent 并确认 MCP 列表出现 codebase-memory-mcp。"
