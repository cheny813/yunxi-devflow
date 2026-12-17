# 薄发行版契约测试（PowerShell 版）：固定版本与 compose 一致，
# configure.ps1 生成完整、幂等且不回显密钥的 .env。
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$script:pass = 0
$script:fail = 0

function Check([string]$Name, [bool]$Ok) {
    if ($Ok) { Write-Output "通过：$Name"; $script:pass++ }
    else { Write-Output "失败：$Name"; $script:fail++ }
}

# --- versions.env 是单一真相源 ---
$vPath = Join-Path $Root 'versions.env'
Check 'versions.env 存在' (Test-Path $vPath)
if (Test-Path $vPath) {
    $versions = @{}
    foreach ($line in Get-Content -LiteralPath $vPath -Encoding UTF8) {
        if ($line -match '^\s*([A-Z_]+)=(.*)$') { $versions[$Matches[1]] = $Matches[2].Trim() }
    }
    Check 'LOOPFORGE_VERSION 固定为 0.4.5' ($versions['LOOPFORGE_VERSION'] -eq '0.4.5')
    Check 'CBM_VERSION 固定为 0.13.0' ($versions['CBM_VERSION'] -eq '0.13.0')
    Check 'CHROME_DEVTOOLS_MCP_VERSION 固定为 1.16.0' ($versions['CHROME_DEVTOOLS_MCP_VERSION'] -eq '1.16.0')
    Check 'MYSQL_VERSION 固定为 8.4' ($versions['MYSQL_VERSION'] -eq '8.4')
}

# --- compose.yaml 固定版本、无浮动 tag、无本地构建 ---
$cPath = Join-Path $Root 'compose.yaml'
if (Test-Path $cPath) {
    $compose = Get-Content -LiteralPath $cPath -Raw -Encoding UTF8
    Check 'compose 固定 loopforge 0.4.5 镜像' ($compose.Contains('ghcr.io/tencent/loopforge:0.4.5'))
    Check 'compose 固定 mysql 8.4 镜像' ($compose.Contains('mysql:8.4'))
    Check 'compose 无浮动 tag' (-not [regex]::IsMatch($compose, 'image:.*:latest'))
    Check 'compose 不做本地构建' (-not [regex]::IsMatch($compose, '(?m)^\s*build:'))
    Check 'compose 数据目录容器内路径与宿主同路径（docker 沙箱可解析）' ($compose.Contains('${LOOPFORGE_DATA_DIR}:${LOOPFORGE_DATA_DIR_IN_CONTAINER:-${LOOPFORGE_DATA_DIR}}') -and $compose.Contains('"-workspaces", "${LOOPFORGE_DATA_DIR_IN_CONTAINER:-${LOOPFORGE_DATA_DIR}}/workspaces"'))
} else {
    Check 'compose.yaml 存在' $false
}

# --- configure.ps1 生成完整、幂等、不回显密钥的 .env ---
$conf = Join-Path $Root 'scripts\configure.ps1'
if (Test-Path $conf) {
    $tmp = Join-Path $Root 'tmp'
    $null = New-Item -ItemType Directory -Force -Path $tmp
    $out = Join-Path $tmp 'test_ps_env.txt'
    if (Test-Path $out) { Remove-Item -LiteralPath $out -Force }
    $null = & $conf -Output $out 2>&1
    Check 'configure.ps1 创建 .env' (Test-Path $out)
    if (Test-Path $out) {
        $text = Get-Content -LiteralPath $out -Raw -Encoding UTF8
        foreach ($key in @('LOOPFORGE_DB_PASSWORD','LOOPFORGE_DB_ROOT_PASSWORD','AGENTFLOW_SESSION_SECRET','AGENTFLOW_CREDENTIAL_KEYS')) {
            Check "configure.ps1 设置强密钥 $key" ([regex]::IsMatch($text, "(?m)^$key=.{16,}"))
        }
        Check 'configure.ps1 生成 kid:base64 凭据密钥' ([regex]::IsMatch($text, '(?m)^AGENTFLOW_CREDENTIAL_KEYS=[A-Za-z0-9_-]{1,32}:[A-Za-z0-9+/]+={0,2}\r?$'))
        # Windows 宿主须显式固定容器内数据目录为 /workspace（无法同路径挂载）
        if ($IsWindows -or $null -eq $IsWindows) {
            Check 'configure.ps1 固定容器内数据目录（Windows）' ([regex]::IsMatch($text, '(?m)^LOOPFORGE_DATA_DIR_IN_CONTAINER=/workspace\r?$'))
        }
        $before = [regex]::Match($text, '(?m)^AGENTFLOW_SESSION_SECRET=(.*)$').Groups[1].Value
        $keysBefore = [regex]::Match($text, '(?m)^AGENTFLOW_CREDENTIAL_KEYS=(.*)\r?$').Groups[1].Value
        $null = & $conf -Output $out 2>&1
        $after = (Get-Content -LiteralPath $out -Raw -Encoding UTF8)
        $afterSecret = [regex]::Match($after, '(?m)^AGENTFLOW_SESSION_SECRET=(.*)$').Groups[1].Value
        $keysAfter = [regex]::Match($after, '(?m)^AGENTFLOW_CREDENTIAL_KEYS=(.*)\r?$').Groups[1].Value
        Check 'configure.ps1 幂等（不轮换密钥）' ($before -eq $afterSecret)
        Check 'configure.ps1 幂等（不轮换凭据密钥）' ($keysBefore -eq $keysAfter)
        $stdout = (& $conf -Output (Join-Path $tmp 'test_ps_env2.txt') 2>&1 | Out-String)
        Check 'configure.ps1 绝不回显密钥' (-not $stdout.Contains($afterSecret))
    }
} else {
    Check 'configure.ps1 存在' $false
}

foreach ($path in @((Join-Path $Root 'tmp\test_ps_env.txt'), (Join-Path $Root 'tmp\test_ps_env2.txt'))) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
}

Write-Output '----'
Write-Output "通过=$($script:pass) 失败=$($script:fail)"
if ($script:fail -eq 0) { exit 0 } else { exit 1 }
