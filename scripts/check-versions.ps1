# 当 compose.yaml 的镜像 tag 与 versions.env 不一致时失败。
# 本脚本位于 scripts/ 下，因此仓库根目录是其上级目录。
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot

$versions = @{}
foreach ($line in Get-Content -LiteralPath (Join-Path $Root 'versions.env') -Encoding UTF8) {
    if ($line -match '^\s*([A-Z_]+)=(.*)$') { $versions[$Matches[1]] = $Matches[2].Trim() }
}
$lfVer = $versions['LOOPFORGE_VERSION']
$myVer = $versions['MYSQL_VERSION']
$cbmVer = $versions['CBM_VERSION']
$composePath = Join-Path $Root 'compose.yaml'
$compose = Get-Content -LiteralPath $composePath -Raw -Encoding UTF8

$fail = $false
$expected = "ghcr.io/tencent/loopforge:$lfVer"
if (-not $compose.Contains($expected)) {
    Write-Output "漂移：compose 的 loopforge 镜像 != $lfVer"; $fail = $true
}
$tags = [regex]::Matches($compose, 'ghcr\.io/tencent/loopforge:([^ "\r\n]+)') |
    ForEach-Object { $_.Value } | Sort-Object -Unique
$unexpected = $tags | Where-Object { $_ -ne $expected }
if ($unexpected) {
    Write-Output "漂移：出现意外的 loopforge tag：$($unexpected -join ', ')"; $fail = $true
}
if (-not $compose.Contains("mysql:$myVer")) {
    Write-Output "漂移：compose 的 mysql 镜像 != $myVer"; $fail = $true
}

if (-not $fail) {
    Write-Output "版本校验：通过（loopforge $lfVer, mysql $myVer, cbm $cbmVer）"
    exit 0
}
exit 1
