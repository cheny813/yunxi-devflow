# 为本发行版生成本地 .env。幂等：保留已有值，重复执行不会轮换凭据。
# 用 .NET 的 RandomNumberGenerator 生成密钥，避免依赖 openssl。
param(
    [string]$Output
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if (-not $Output) { $Output = Join-Path $Root '.env' }

function New-Secret {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([System.BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
}

function New-CredentialKey {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return "dev:$([Convert]::ToBase64String($bytes))"
}

function Get-Existing([string]$Key) {
    if (-not (Test-Path $Output)) { return '' }
    $line = Get-Content -LiteralPath $Output -Encoding UTF8 |
        Where-Object { $_ -match "^$Key=(.*)$" } | Select-Object -First 1
    if ($line -match "^$Key=(.*)$") { return $Matches[1] }
    return ''
}

function Ensure-Line([string]$Key) {
    $value = Get-Existing $Key
    if (-not $value) { $value = New-Secret }
    return "$Key=$value"
}

function Ensure-CredentialKeys {
    $value = Get-Existing 'AGENTFLOW_CREDENTIAL_KEYS'
    if ($value -notmatch '^[A-Za-z0-9_-]{1,32}:[A-Za-z0-9+/]+={0,2}$') { $value = New-CredentialKey }
    return "AGENTFLOW_CREDENTIAL_KEYS=$value"
}

$dataDir = Get-Existing 'LOOPFORGE_DATA_DIR'
if (-not $dataDir) { $dataDir = Join-Path $Root 'runtime\loopforge-data' }

$lines = @(
    '# 由 scripts/configure.ps1 生成。请妥善保管本文件（已被 git 忽略）。'
    'COMPOSE_PROJECT_NAME=yunxi-devflow'
    "LOOPFORGE_DATA_DIR=$dataDir"
    # Windows 宿主无法把数据目录挂回同名容器内路径（compose 挂载目标必须是 POSIX
    # 路径），显式固定为 /workspace；此时 LoopForge 的 docker 沙箱不可用。
    if ($IsWindows -or $null -eq $IsWindows) { 'LOOPFORGE_DATA_DIR_IN_CONTAINER=/workspace' }
    'LOOPFORGE_BIND=${LOOPFORGE_BIND:-127.0.0.1}'
    'AGENTFLOW_HTTP_PORT=${AGENTFLOW_HTTP_PORT:-8090}'
    'AGENTFLOW_ALLOW_SIGNUP=false'
    (Ensure-Line 'LOOPFORGE_DB_PASSWORD')
    (Ensure-Line 'LOOPFORGE_DB_ROOT_PASSWORD')
    (Ensure-Line 'AGENTFLOW_SESSION_SECRET')
    (Ensure-CredentialKeys)
)
$content = ($lines -join "`n") + "`n"

# 显式 UTF-8 无 BOM：.env 不能带 BOM，否则 compose 读取首行变量会失败。
[System.IO.File]::WriteAllText($Output, $content, [System.Text.UTF8Encoding]::new($false))
Write-Output "已写入 $Output（密钥在本地生成，未打印）。"
