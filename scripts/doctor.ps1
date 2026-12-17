# 运维主机的前置检查。-List 只打印检查项名称。
param([switch]$List)

$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$checks = @('docker', 'compose', 'openssl', 'pinned-versions', 'docker-socket')

if ($List) {
    $checks -join ' '
    exit 0
}

$script:fail = 0
# 只有 MISS 会阻断前置检查；WARN 仅作提示（Windows 的 Docker Desktop 使用命名管道）。
function Report([string]$Level, [string]$Message) {
    Write-Output "[$Level] $Message"
    if ($Level -eq 'MISS') { $script:fail++ }
}

if (Get-Command docker -ErrorAction SilentlyContinue) { Report 'OK' 'docker 已安装' }
else { Report 'MISS' '未找到 docker' }

if (Get-Command docker -ErrorAction SilentlyContinue) {
    $composeOk = $false
    try { $null = docker compose version 2>&1; if ($LASTEXITCODE -eq 0) { $composeOk = $true } } catch {}
    if ($composeOk) { Report 'OK' 'docker compose 可用' }
    else { Report 'MISS' 'docker compose 不可用' }
} else {
    Report 'MISS' 'docker compose 不可用'
}

if (Get-Command openssl -ErrorAction SilentlyContinue) { Report 'OK' 'openssl 已安装' }
else { Report 'WARN' '未找到 openssl（PowerShell 版生成密钥不依赖它）' }

# 从 versions.env 读取版本并核对 compose.yaml
$versions = @{}
foreach ($line in Get-Content -LiteralPath (Join-Path $Root 'versions.env') -Encoding UTF8) {
    if ($line -match '^\s*([A-Z_]+)=(.*)$') { $versions[$Matches[1]] = $Matches[2].Trim() }
}
$compose = Get-Content -LiteralPath (Join-Path $Root 'compose.yaml') -Raw -Encoding UTF8
$lfVer = $versions['LOOPFORGE_VERSION']
$myVer = $versions['MYSQL_VERSION']
if ($compose.Contains("loopforge:$lfVer") -and $compose.Contains("mysql:$myVer")) {
    Report 'OK' '固定版本与 compose.yaml 一致'
} else {
    Report 'MISS' '固定版本与 compose.yaml 不一致（已漂移）'
}

# Windows 没有 /var/run/docker.sock，用 docker info 判断引擎可达性。
$dockerOk = $false
try { $null = docker info 2>&1; if ($LASTEXITCODE -eq 0) { $dockerOk = $true } } catch {}
if ($dockerOk) { Report 'OK' 'Docker 引擎可达' }
else { Report 'WARN' 'Docker 引擎不可达（请确认 Docker Desktop 已启动）' }

Write-Output '----'
if ($script:fail -eq 0) { Write-Output 'doctor: 通过'; exit 0 }
else { Write-Output "doctor: $($script:fail) 项缺失"; exit 1 }
