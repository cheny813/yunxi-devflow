# check-versions.ps1 必须在版本漂移时失败、在一致的代码树上通过。
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$script:pass = 0
$script:fail = 0

function Check([string]$Name, [bool]$Ok) {
    if ($Ok) { Write-Output "通过：$Name"; $script:pass++ }
    else { Write-Output "失败：$Name"; $script:fail++ }
}

$scriptPath = Join-Path $Root 'scripts\check-versions.ps1'
Check 'check-versions.ps1 存在' (Test-Path $scriptPath)
if (-not (Test-Path $scriptPath)) {
    Write-Output "通过=0 失败=1"; exit 1
}

$null = & $scriptPath 2>&1
Check '一致的代码树通过校验' ($LASTEXITCODE -eq 0)

# 在复制的代码树上模拟漂移，保留 scripts/ 子目录布局。
$tmp = Join-Path $Root 'tmp\ps_drift'
if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
$null = New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'scripts')
Copy-Item -LiteralPath $scriptPath -Destination (Join-Path $tmp 'scripts\check-versions.ps1')
Copy-Item -LiteralPath (Join-Path $Root 'versions.env') -Destination (Join-Path $tmp 'versions.env')
$composeText = Get-Content -LiteralPath (Join-Path $Root 'compose.yaml') -Raw -Encoding UTF8
$drifted = $composeText.Replace('loopforge:0.4.5', 'loopforge:9.9.9')
[System.IO.File]::WriteAllText((Join-Path $tmp 'compose.yaml'), $drifted, [System.Text.UTF8Encoding]::new($false))
$null = & (Join-Path $tmp 'scripts\check-versions.ps1') 2>&1
Check '漂移的代码树被判失败' ($LASTEXITCODE -ne 0)
if (Test-Path $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }

Write-Output "----"
Write-Output "通过=$($script:pass) 失败=$($script:fail)"
if ($script:fail -eq 0) { exit 0 } else { exit 1 }
